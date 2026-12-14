defmodule LoyaltyEngineApi.MemberWallets.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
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

    ada = %{name: "Ada", email: "ada.t26@example.com"}
    %{member_id: ada_id, wallet_id: ada_wallet} = enrol_member!(ada, acme.public_id)
    enrol_member!(Map.put(ada, :customer_reference, "G-1"), globex.public_id)

    %{member_id: lin_id, wallet_id: lin_wallet} =
      enrol_member!(%{name: "Lin", email: "lin.t26@example.com"}, acme.public_id)

    {:ok, _earned} = move(:earn_points, acme, ada_wallet, "ACME", 50, "e-1")
    {:ok, redeemed} = move(:redeem_points, acme, ada_wallet, "ACME", 20, "r-1")
    {:ok, _miles} = move(:earn_points, globex, ada_wallet, "GLX", 7, "e-2")
    {:ok, _lin} = move(:earn_points, acme, lin_wallet, "ACME", 99, "e-3")

    {:ok, _reversal} =
      Ledger.reverse_transaction(
        acme.public_id,
        %{
          transaction_id: redeemed.public_id,
          reason: "refund",
          idempotency_key: "v-1"
        },
        LoyaltyEngine.TestActors.user!()
      )

    user = member_user!(ada_id)

    %{
      member_conn: user_conn(user),
      user: user,
      ada_wallet: ada_wallet,
      lin_id: lin_id
    }
  end

  defp partner_with_program!(name, program, currency) do
    {:ok, partner} = Partners.register(%{name: name})

    {:ok, _program} =
      Ledger.create_program(partner.public_id, %{name: program, currency: currency})

    partner
  end

  defp move(fun, partner, wallet_id, currency, amount, key) do
    apply(Ledger, fun, [
      partner.public_id,
      %{wallet_id: wallet_id, currency: currency, amount: amount, idempotency_key: key},
      LoyaltyEngine.TestActors.user!()
    ])
  end

  # A member's user, linked as their sign-in links them (D67).
  defp member_user!(member_id) do
    {:ok, user} = Identity.register_user(%{email: "ada.t26@example.com"})
    TokenStore.link_member(user, member_id)
  end

  defp user_conn(user) do
    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    put_req_header(build_conn(), "authorization", "Bearer " <> secret)
  end

  defp attributes(document), do: Enum.map(document["data"], & &1["attributes"])

  describe "GET /api/v1/me/wallets" do
    test "[BE_9_2] lists the member's balance in every program, and nothing of others",
         %{member_conn: conn} do
      conn = get(conn, ~p"/api/v1/me/wallets")
      document = json_response(conn, 200, @media_type)

      assert attributes(document) == [
               %{
                 "partnerName" => "Acme",
                 "programName" => "Acme Points",
                 "currency" => "ACME",
                 "balance" => 50
               },
               %{
                 "partnerName" => "Globex",
                 "programName" => "Globex Miles",
                 "currency" => "GLX",
                 "balance" => 7
               }
             ]

      assert Enum.all?(document["data"], &(&1["type"] == "memberAccounts"))
      assert document["links"] == %{"self" => "/api/v1/me/wallets"}
    end
  end

  describe "GET /api/v1/me/transactions" do
    test "[BE_9_2] lists the member's movements in every program, newest first, and nothing of others",
         %{member_conn: conn} do
      conn = get(conn, ~p"/api/v1/me/transactions")
      document = json_response(conn, 200, @media_type)

      assert document["data"] |> attributes_without_time() == [
               movement("reversal", 20, "Acme", "Acme Points", "ACME", "refund"),
               movement("earn", 7, "Globex", "Globex Miles", "GLX", nil),
               movement("redeem", -20, "Acme", "Acme Points", "ACME", nil),
               movement("earn", 50, "Acme", "Acme Points", "ACME", nil)
             ]

      assert Enum.all?(document["data"], &(&1["type"] == "memberMovements"))
      assert document["meta"] == %{"total" => 4}
    end

    test "[BE_9_2] pages the movements as the other collections", %{member_conn: conn} do
      conn = get(conn, "/api/v1/me/transactions?page[number]=2&page[size]=3")
      document = json_response(conn, 200, @media_type)

      assert [%{"attributes" => %{"kind" => "earn", "amount" => 50}}] = document["data"]
      assert document["links"]["prev"] == "/api/v1/me/transactions?page[number]=1&page[size]=3"

      conn = get(conn, "/api/v1/me/transactions?page[size]=0")
      assert [%{"code" => "bad_request"}] = json_response(conn, 400, @media_type)["errors"]
    end
  end

  test "[BE_9_2] answers 403 to a user who is not a member, and 401 without credentials" do
    {:ok, user} = Identity.register_user(%{email: "op.t26@example.com", operator: true})

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    conn = put_req_header(build_conn(), "authorization", "Bearer " <> secret)

    for path <- [~p"/api/v1/me/wallets", ~p"/api/v1/me/transactions"] do
      response = get(conn, path)

      assert [%{"code" => "member_required"}] =
               json_response(response, 403, @media_type)["errors"]

      assert [%{"code" => "unauthenticated"}] =
               json_response(get(build_conn(), path), 401, @media_type)["errors"]
    end
  end

  test "[BE_9_6] lists the balances of two linked members by account, oldest first",
       %{member_conn: conn, user: user, ada_wallet: ada_wallet, lin_id: lin_id} do
    TokenStore.link_member(user, lin_id)

    # Ada's wallet, older than Lin's, opens its third account after Lin's first.
    initech = partner_with_program!("Initech", "Initech Points", "INI")

    enrol_member!(
      %{name: "Ada", email: "ada.t26@example.com", customer_reference: "I-1"},
      initech.public_id
    )

    {:ok, _earned} = move(:earn_points, initech, ada_wallet, "INI", 5, "e-4")

    document = conn |> get(~p"/api/v1/me/wallets") |> json_response(200, @media_type)

    assert for(
             %{"currency" => currency, "balance" => balance} <- attributes(document),
             do: {currency, balance}
           ) == [{"ACME", 50}, {"GLX", 7}, {"ACME", 99}, {"INI", 5}]
  end

  defp movement(kind, amount, partner, program, currency, reason) do
    %{
      "kind" => kind,
      "amount" => amount,
      "partnerName" => partner,
      "programName" => program,
      "currency" => currency,
      "reason" => reason
    }
  end

  defp attributes_without_time(data) do
    Enum.map(data, fn %{"attributes" => attributes} ->
      assert {:ok, _at, 0} = DateTime.from_iso8601(attributes["insertedAt"])
      Map.delete(attributes, "insertedAt")
    end)
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
