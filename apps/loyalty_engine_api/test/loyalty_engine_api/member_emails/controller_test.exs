defmodule LoyaltyEngineApi.MemberEmails.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  @media_type "application/vnd.api+json"

  setup :verify_on_exit!

  setup do
    for store <- [
          Identity.Adapters.Ecto.UserStore,
          TokenStore,
          Partners.Adapters.Ecto.PartnerStore,
          Ledger.Adapters.Ecto.ProgramStore,
          Ledger.Adapters.Ecto.WalletStore,
          Ledger.Adapters.Ecto.LedgerStore,
          Ledger.Adapters.Ecto.OverviewStore,
          LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
          LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer,
          LoyaltyEngine.Bridges.MemberIdentities
        ],
        do: stub_with_adapter(store)

    acme = partner_with_program!("Acme", "Acme Points", "ACME")
    globex = partner_with_program!("Globex", "Globex Miles", "GLX")

    %{member_id: home_id, wallet_id: home_wallet} =
      enrol_member!(%{name: "Ada", email: "ada.t25@home.example"}, acme.public_id)

    %{wallet_id: work_wallet} =
      enrol_member!(%{name: "Ada L.", email: "ada.t25@work.example"}, globex.public_id)

    {:ok, _earned} = earn(acme, home_wallet, "ACME", 50, "e-1")
    {:ok, _miles} = earn(globex, work_wallet, "GLX", 7, "e-2")

    %{member_conn: member_conn(home_id)}
  end

  defp partner_with_program!(name, program, currency) do
    {:ok, partner} = Partners.register(%{name: name})

    {:ok, _program} =
      Ledger.create_program(partner.public_id, %{name: program, currency: currency})

    partner
  end

  defp earn(partner, wallet_id, currency, amount, key) do
    Ledger.earn_points(
      partner.public_id,
      %{
        wallet_id: wallet_id,
        currency: currency,
        amount: amount,
        idempotency_key: key
      },
      LoyaltyEngine.TestActors.user!()
    )
  end

  # A member's user, linked as their sign-in links them (D67), with a token.
  defp member_conn(member_id) do
    {:ok, user} = Identity.register_user(%{email: "ada.t25@home.example"})
    TokenStore.link_member(user, member_id)

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    put_req_header(build_conn(), "authorization", "Bearer " <> secret)
  end

  defp add_email(conn, email) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/me/emails", %{
      "data" => %{"type" => "emails", "attributes" => %{"email" => email}}
    })
  end

  defp verify(token) do
    build_conn()
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/email-verifications", %{
      "data" => %{"type" => "emailVerifications", "attributes" => %{"token" => token}}
    })
  end

  defp currencies(conn) do
    conn
    |> get(~p"/api/v1/me/wallets")
    |> json_response(200, @media_type)
    |> Map.fetch!("data")
    |> Enum.map(& &1["attributes"]["currency"])
  end

  test "[BE_9_4] a member verifies another email and sees the wallets of its member",
       %{member_conn: conn} do
    test = self()

    expect(SignInLinkSenderMock, :deliver_email_verification, fn to, link ->
      send(test, {:verification, to, link})
      :ok
    end)

    assert currencies(conn) == ["ACME"]

    response = add_email(conn, "ada.t25@work.example")
    assert %{"meta" => %{"message" => _sent}} = json_response(response, 202, @media_type)
    assert_received {:verification, "ada.t25@work.example", link}
    "https://app.test/verify-email#token=" <> token = link

    assert verify(token).status == 204
    assert currencies(conn) == ["ACME", "GLX"]

    movements = conn |> get(~p"/api/v1/me/transactions") |> json_response(200, @media_type)
    assert Enum.map(movements["data"], & &1["attributes"]["amount"]) == [7, 50]

    assert [%{"code" => "invalid_verification_link"}] =
             json_response(verify(token), 401, @media_type)["errors"]
  end

  test "[BE_9_4] rejects an invalid email, and a request from a user who is not a member",
       %{member_conn: conn} do
    assert [%{"code" => "invalid_format", "source" => %{"pointer" => "/data/attributes/email"}}] =
             json_response(add_email(conn, "ada"), 422, @media_type)["errors"]

    {:ok, user} = Identity.register_user(%{email: "op.t25@example.com", operator: true})

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    operator = put_req_header(build_conn(), "authorization", "Bearer " <> secret)

    assert [%{"code" => "member_required"}] =
             json_response(add_email(operator, "op.t25@work.example"), 403, @media_type)["errors"]
  end

  test "[BE_9_9] answers 429 after 5 requests for an email in an hour", %{member_conn: conn} do
    stub(SignInLinkSenderMock, :deliver_email_verification, fn _to, _link -> :ok end)
    email = "ada-#{System.unique_integer([:positive])}@work.example"

    # An address of its own, whose limit no other test counts towards.
    conn = %{conn | remote_ip: {10, :rand.uniform(255), :rand.uniform(255), :rand.uniform(255)}}

    for _attempt <- 1..5, do: assert(add_email(conn, email).status == 202)

    response = add_email(conn, email)

    assert [%{"code" => "too_many_requests", "detail" => detail}] =
             json_response(response, 429, @media_type)["errors"]

    assert detail == "too many links were requested; try again later"
    assert [retry_after] = get_resp_header(response, "retry-after")
    assert String.to_integer(retry_after) in 1..3600
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
