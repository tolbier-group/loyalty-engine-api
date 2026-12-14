defmodule LoyaltyEngineApi.Operator.OperatorsControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Bridges.MemberIdentities
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

  @media_type "application/vnd.api+json"

  setup :verify_on_exit!

  setup do
    for store <- [UserStore, TokenStore, ApiKeyStore, PartnerStore, MemberStore, MemberIdentities],
        do: stub_with_adapter(store)

    {:ok, operator} = Identity.register_user(%{email: "op.t30@example.com", operator: true})
    %{operator: operator, op: token!(operator)}
  end

  defp token!(user) do
    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    secret
  end

  defp bearer(secret), do: put_req_header(build_conn(), "authorization", "Bearer " <> secret)

  defp invite(conn, email) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(
      ~p"/api/v1/operator/operators",
      Jason.encode!(%{"data" => %{"type" => "users", "attributes" => %{"email" => email}}})
    )
  end

  defp document(conn, status) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [@media_type]
    Jason.decode!(conn.resp_body)
  end

  defp audit_entries(op) do
    %{"data" => entries} =
      op |> bearer() |> get(~p"/api/v1/operator/audit-entries") |> document(200)

    Enum.map(entries, & &1["attributes"])
  end

  test "[BE_8_20] an operator invites an operator, listed as invited until they sign in",
       %{op: op, operator: operator} do
    test = self()

    expect(SignInLinkSenderMock, :deliver_operator_invitation, fn to, link ->
      send(test, {:invitation, to, link})
      :ok
    end)

    assert %{
             "data" => %{
               "type" => "users",
               "id" => grace_id,
               "attributes" => %{
                 "email" => "grace.t30@example.com",
                 "status" => "invited",
                 "lastSignedInAt" => nil
               }
             }
           } = op |> bearer() |> invite("grace.t30@example.com") |> document(201)

    assert_received {:invitation, "grace.t30@example.com",
                     "https://app.test/sign-in#token=" <> token}

    assert %{"data" => [%{"id" => op_id}, %{"id" => ^grace_id}]} =
             op |> bearer() |> get(~p"/api/v1/operator/operators") |> document(200)

    assert op_id == operator.public_id
    assert {:ok, _signed_in} = Identity.sign_in(token)

    assert %{"data" => [_op, %{"attributes" => %{"status" => "active", "lastSignedInAt" => at}}]} =
             op |> bearer() |> get(~p"/api/v1/operator/operators") |> document(200)

    assert is_binary(at)

    assert [%{"action" => "operator_invited", "partner" => nil, "details" => details} | _] =
             audit_entries(op)

    assert details == %{"userId" => grace_id, "email" => "grace.t30@example.com"}
  end

  test "[BE_8_20] revokes another operator, whose tokens stop working, but never oneself",
       %{op: op, operator: operator} do
    {:ok, grace} = Identity.register_user(%{email: "grace.t30@example.com", operator: true})
    grace_token = token!(grace)

    assert %{"errors" => [%{"code" => "operator_self_revocation"}]} =
             op
             |> bearer()
             |> delete(~p"/api/v1/operator/operators/#{operator.public_id}")
             |> document(409)

    assert op
           |> bearer()
           |> delete(~p"/api/v1/operator/operators/#{grace.public_id}")
           |> response(204)

    assert grace_token |> bearer() |> get(~p"/api/v1/me") |> response(401)

    assert op
           |> bearer()
           |> delete(~p"/api/v1/operator/operators/#{grace.public_id}")
           |> document(404)

    assert [%{"action" => "operator_revoked", "details" => details} | _] = audit_entries(op)
    assert details == %{"userId" => grace.public_id, "email" => "grace.t30@example.com"}
  end

  test "[BE_8_20] rejects an invalid or taken email, and anyone but an operator", %{op: op} do
    {:ok, acme} = Partners.register(%{name: "Operators Test Partner"})
    {:ok, ada} = Identity.register_user(%{email: "ada.t30@acme.com", partner_id: acme.public_id})

    assert %{"errors" => [%{"code" => "invalid_format"}]} =
             op |> bearer() |> invite("nope") |> document(422)

    assert %{"errors" => [%{"code" => "taken"}]} =
             op |> bearer() |> invite("ada.t30@acme.com") |> document(422)

    for request <- [&get(&1, ~p"/api/v1/operator/operators"), &invite(&1, "kim.t30@example.com")] do
      assert %{"errors" => [%{"code" => "operator_required"}]} =
               ada |> token!() |> bearer() |> request.() |> document(403)
    end
  end
end
