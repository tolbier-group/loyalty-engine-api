defmodule LoyaltyEngineApi.PartnerUsers.ControllerTest do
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

    {:ok, acme} = Partners.register(%{name: "Acme"})
    {:ok, globex} = Partners.register(%{name: "Globex"})

    %{
      acme: acme,
      globex: globex,
      ada: user_token!("ada.t32@acme.com", partner_id: acme.public_id),
      operator: user_token!("op.t32@example.com", operator: true)
    }
  end

  defp user_token!(email, attrs) do
    {:ok, user} = Identity.register_user(Map.new([{:email, email} | attrs]))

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
      ~p"/api/v1/users",
      Jason.encode!(%{"data" => %{"type" => "users", "attributes" => %{"email" => email}}})
    )
  end

  defp expect_invitation do
    test = self()

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner ->
      send(test, {:invitation, to, link, partner})
      :ok
    end)
  end

  test "[BE_7_14] a partner user invites a colleague, who signs in as a user of the partner",
       %{ada: ada, acme: acme, operator: operator} do
    expect_invitation()

    conn = ada |> bearer() |> invite("lin.t32@acme.com")

    assert %{
             "data" => %{
               "type" => "users",
               "id" => id,
               "attributes" => %{"email" => "lin.t32@acme.com", "roles" => ["partner_user"]}
             }
           } = document(conn, 201)

    assert_received {:invitation, "lin.t32@acme.com", "https://app.test/sign-in#token=" <> token,
                     "Acme"}

    assert {:ok, %{user: user}} = Identity.sign_in(token)
    assert {user.public_id, user.partner_id} == {id, acme.public_id}

    assert %{"data" => [entry | _]} =
             operator |> bearer() |> get(~p"/api/v1/operator/audit-entries") |> document(200)

    assert %{
             "action" => "user_invited",
             "partner" => %{"id" => acme_id},
             "subject" => %{"type" => "users", "id" => ^id},
             "details" => %{"email" => "lin.t32@acme.com"}
           } = entry["attributes"]

    assert acme_id == acme.public_id
  end

  test "[BE_7_14] an operator invites a user to the partner they act for",
       %{operator: operator, globex: globex} do
    expect_invitation()

    conn =
      operator
      |> bearer()
      |> put_req_header("x-partner-id", globex.public_id)
      |> invite("kim.t32@globex.com")

    assert document(conn, 201)
    assert_received {:invitation, "kim.t32@globex.com", _link, "Globex"}
  end

  test "[BE_7_14] rejects an invalid or taken email, a user of no partner, and an API key",
       %{ada: ada} do
    assert %{"errors" => [%{"code" => "invalid_format", "source" => %{"pointer" => pointer}}]} =
             ada |> bearer() |> invite("nope") |> document(422)

    assert pointer == "/data/attributes/email"

    assert %{"errors" => [%{"code" => "taken"}]} =
             ada |> bearer() |> invite("ada.t32@acme.com") |> document(422)

    nobody = user_token!("nobody.t32@example.com", [])

    assert %{"errors" => [%{"code" => "partner_user_required"}]} =
             nobody |> bearer() |> invite("lin.t32@acme.com") |> document(403)

    %{"data" => %{"attributes" => %{"key" => key}}} =
      ada
      |> bearer()
      |> put_req_header("content-type", @media_type)
      |> post(
        ~p"/api/v1/api-keys",
        Jason.encode!(%{"data" => %{"type" => "apiKeys", "attributes" => %{"name" => "POS"}}})
      )
      |> document(201)

    assert %{"errors" => [%{"code" => "api_key_not_allowed"}]} =
             key |> bearer() |> invite("lin.t32@acme.com") |> document(403)
  end

  defp document(conn, status) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [@media_type]
    Jason.decode!(conn.resp_body)
  end

  test "[BE_7_24] lists the partner's users, oldest first, to its users and operators",
       %{ada: ada, operator: operator, acme: acme, globex: globex} do
    {:ok, _lin} = Identity.register_user(%{email: "lin.t32@acme.com", partner_id: acme.public_id})

    {:ok, _kim} =
      Identity.register_user(%{email: "kim.t32@globex.com", partner_id: globex.public_id})

    emails = fn conn ->
      for user <- document(conn, 200)["data"], do: user["attributes"]["email"]
    end

    assert ada |> bearer() |> get(~p"/api/v1/users") |> emails.() == [
             "ada.t32@acme.com",
             "lin.t32@acme.com"
           ]

    assert operator
           |> bearer()
           |> put_req_header("x-partner-id", globex.public_id)
           |> get(~p"/api/v1/users")
           |> emails.() == ["kim.t32@globex.com"]

    nobody = user_token!("nobody.t32@example.com", [])

    assert %{"errors" => [%{"code" => "partner_user_required"}]} =
             nobody |> bearer() |> get(~p"/api/v1/users") |> document(403)
  end
end
