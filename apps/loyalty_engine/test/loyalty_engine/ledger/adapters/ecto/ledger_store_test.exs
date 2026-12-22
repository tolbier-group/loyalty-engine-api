defmodule LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  # The programs these tests insert belong to the demo partner.
  @partner LoyaltyEngine.Partners.demo_partner_id()

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.OverviewStore
  alias LoyaltyEngine.Ledger.Discrepancy
  alias LoyaltyEngine.Ledger.Entry
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction

  setup do
    member_id = insert_member!("ada.t11@example.com")
    wallet_id = insert_wallet!(member_id)

    %{rows: [[public_id]]} =
      Repo.query!("SELECT public_id FROM ledger.wallets WHERE id = $1", [wallet_id])

    program_id = insert_program!("ACME")

    %{
      wallet: Ecto.UUID.load!(public_id),
      wallet_id: wallet_id,
      issuance: insert_system_account!(program_id, "issuance"),
      redemption: insert_system_account!(program_id, "redemption")
    }
  end

  defp request(ctx, overrides \\ %{}) do
    {:ok, request} =
      %{wallet_id: ctx.wallet, currency: "ACME", amount: 100, idempotency_key: "order-42"}
      |> Map.merge(overrides)
      |> then(&MovementRequest.validate(:earn, &1))

    request
  end

  defp redeem_request(ctx, overrides) do
    {:ok, request} =
      %{wallet_id: ctx.wallet, currency: "ACME", amount: 30, idempotency_key: "discount-7"}
      |> Map.merge(overrides)
      |> then(&MovementRequest.validate(:redeem, &1))

    request
  end

  defp member_balance(wallet_id) do
    %{rows: rows} =
      Repo.query!("SELECT balance FROM ledger.accounts WHERE wallet_id = $1", [wallet_id])

    rows
  end

  test "[BE_6_8] earns into a new member account with balanced entries", ctx do
    assert {:ok, %Transaction{type: :earn, idempotency_key: "order-42", entries: entries}} =
             LedgerStore.earn(@partner, request(ctx, %{external_reference: "receipt-7"}))

    %{rows: [[member_account]]} =
      Repo.query!("SELECT id FROM ledger.accounts WHERE wallet_id = $1", [ctx.wallet_id])

    assert Enum.sort(Enum.map(entries, &{&1.account_id, &1.amount})) ==
             Enum.sort([{ctx.issuance, -100}, {member_account, 100}])

    assert member_balance(ctx.wallet_id) == [[100]]
    assert count("ledger.transactions") == 1
    assert count("ledger.entries") == 2
    assert Repo.query!("SET CONSTRAINTS ALL IMMEDIATE").num_rows == 0
  end

  test "[BE_6_8] adds a later earn to the same member account", ctx do
    {:ok, _first} = LedgerStore.earn(@partner, request(ctx))

    {:ok, _second} =
      LedgerStore.earn(@partner, request(ctx, %{amount: 50, idempotency_key: "order-43"}))

    assert member_balance(ctx.wallet_id) == [[150]]
    assert count("ledger.transactions") == 2
  end

  test "[BE_6_8] earns in the demo program created by the migrations", ctx do
    assert {:ok, %Transaction{}} = LedgerStore.earn(@partner, request(ctx, %{currency: "DEMO"}))
    assert member_balance(ctx.wallet_id) == [[100]]
  end

  test "[BE_6_8] returns the original transaction for a retry, without earning twice", ctx do
    {:ok, original} = LedgerStore.earn(@partner, request(ctx))

    assert {:ok, retry} = LedgerStore.earn(@partner, request(ctx))
    assert retry.id == original.id
    assert [%Entry{}, %Entry{}] = retry.entries
    assert member_balance(ctx.wallet_id) == [[100]]
    assert count("ledger.transactions") == 1
    assert count("ledger.entries") == 2
  end

  test "[BE_6_8] rejects a key reused for another request, without changing anything", ctx do
    {:ok, _original} = LedgerStore.earn(@partner, request(ctx))

    assert LedgerStore.earn(@partner, request(ctx, %{amount: 50})) ==
             {:error, :idempotency_key_reused}

    assert member_balance(ctx.wallet_id) == [[100]]
    assert count("ledger.transactions") == 1
  end

  test "[BE_6_8] rejects an unknown wallet or program, without storing anything", ctx do
    assert LedgerStore.earn(@partner, request(ctx, %{wallet_id: Ecto.UUID.generate()})) ==
             {:error, :wallet_not_found}

    assert LedgerStore.earn(@partner, request(ctx, %{currency: "NOPE"})) ==
             {:error, :program_not_found}

    assert count("ledger.accounts WHERE kind = 'member'") == 0
    assert count("ledger.transactions") == 0
  end

  describe "redeem/1" do
    setup ctx do
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))
      :ok
    end

    test "[BE_6_9] redeems from the member account into the redemption account", ctx do
      assert {:ok, %Transaction{type: :redeem, entries: entries}} =
               LedgerStore.redeem(@partner, redeem_request(ctx, %{}))

      assert Enum.map(entries, & &1.amount) |> Enum.sort() == [-30, 30]
      assert Enum.any?(entries, &(&1.account_id == ctx.redemption and &1.amount == 30))
      assert member_balance(ctx.wallet_id) == [[70]]
      assert Repo.query!("SET CONSTRAINTS ALL IMMEDIATE").num_rows == 0
    end

    test "[BE_6_9] redeems the whole balance down to zero", ctx do
      assert {:ok, _redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{amount: 100}))
      assert member_balance(ctx.wallet_id) == [[0]]
    end

    test "[BE_6_9] rejects more points than the balance, recording nothing", ctx do
      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{amount: 101})) ==
               {:error, :insufficient_balance}

      assert member_balance(ctx.wallet_id) == [[100]]
      assert count("ledger.transactions") == 1
      assert count("ledger.entries") == 2
    end

    test "[BE_6_9] rejects a redemption in a program without an account, opening none", ctx do
      program_id = insert_program!("BETA")
      insert_system_account!(program_id, "redemption")

      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{currency: "BETA"})) ==
               {:error, :insufficient_balance}

      assert count("ledger.accounts WHERE kind = 'member'") == 1
    end

    test "[BE_6_9] returns the original redemption for a retry, without redeeming twice", ctx do
      {:ok, original} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))

      assert {:ok, %Transaction{id: id}} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      assert id == original.id
      assert member_balance(ctx.wallet_id) == [[70]]
    end

    test "[BE_6_9] rejects a key already used, even by an earn", ctx do
      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{idempotency_key: "order-42"})) ==
               {:error, :idempotency_key_reused}

      assert member_balance(ctx.wallet_id) == [[100]]
    end

    test "[BE_6_9] rejects an unknown wallet or program", ctx do
      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{wallet_id: Ecto.UUID.generate()})) ==
               {:error, :wallet_not_found}

      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{currency: "NOPE"})) ==
               {:error, :program_not_found}
    end
  end

  describe "reverse/1" do
    setup ctx do
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))
      %{earn: earn}
    end

    defp reversal_request(transaction, overrides \\ %{}) do
      {:ok, request} =
        %{transaction_id: transaction.public_id, reason: "refund", idempotency_key: "undo-1"}
        |> Map.merge(overrides)
        |> ReversalRequest.validate()

      request
    end

    defp entry_amounts(transaction),
      do: transaction.entries |> Enum.map(&{&1.account_id, &1.amount}) |> Enum.sort()

    test "[BE_6_10] reverses an earn with the opposite entries, restoring the balance", ctx do
      assert {:ok, reversal} = LedgerStore.reverse(@partner, reversal_request(ctx.earn))

      assert %Transaction{type: :reversal, reason: "refund"} = reversal
      assert reversal.reverses_id == ctx.earn.id

      assert entry_amounts(reversal) ==
               ctx.earn |> entry_amounts() |> Enum.map(fn {id, amount} -> {id, -amount} end)

      assert member_balance(ctx.wallet_id) == [[0]]
      assert count("ledger.transactions") == 2
      assert Repo.query!("SET CONSTRAINTS ALL IMMEDIATE").num_rows == 0
    end

    test "[BE_6_10] reverses a redemption, giving the points back", ctx do
      {:ok, redemption} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))

      assert {:ok, _reversal} = LedgerStore.reverse(@partner, reversal_request(redemption))
      assert member_balance(ctx.wallet_id) == [[100]]
    end

    test "[BE_6_10] rejects reversing an earn whose points were spent, recording nothing", ctx do
      {:ok, _redemption} = LedgerStore.redeem(@partner, redeem_request(ctx, %{amount: 80}))

      assert LedgerStore.reverse(@partner, reversal_request(ctx.earn)) ==
               {:error, :insufficient_balance}

      assert member_balance(ctx.wallet_id) == [[20]]
      assert count("ledger.transactions") == 2
    end

    test "[BE_6_10] reverses a transaction at most once", ctx do
      {:ok, _reversal} = LedgerStore.reverse(@partner, reversal_request(ctx.earn))

      assert LedgerStore.reverse(
               @partner,
               reversal_request(ctx.earn, %{idempotency_key: "undo-2"})
             ) ==
               {:error, :already_reversed}

      assert member_balance(ctx.wallet_id) == [[0]]
    end

    test "[BE_6_10] returns the original reversal for a retry, without reversing twice", ctx do
      {:ok, reversal} = LedgerStore.reverse(@partner, reversal_request(ctx.earn))

      assert {:ok, %Transaction{id: id}} =
               LedgerStore.reverse(@partner, reversal_request(ctx.earn))

      assert id == reversal.id
      assert count("ledger.transactions") == 2
    end

    test "[BE_6_10] rejects reversing a reversal", ctx do
      {:ok, reversal} = LedgerStore.reverse(@partner, reversal_request(ctx.earn))

      assert LedgerStore.reverse(
               @partner,
               reversal_request(reversal, %{idempotency_key: "undo-2"})
             ) ==
               {:error, :not_reversible}
    end

    test "[BE_6_10] rejects an unknown transaction or reason", ctx do
      unknown = %Transaction{public_id: Ecto.UUID.generate()}

      assert LedgerStore.reverse(@partner, reversal_request(unknown)) ==
               {:error, :transaction_not_found}

      assert LedgerStore.reverse(@partner, reversal_request(ctx.earn, %{reason: "whim"})) ==
               {:error, :unknown_reason}

      assert count("ledger.transactions") == 1
    end
  end

  describe "reconcile/0" do
    setup ctx do
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      {:ok, _reversal} = LedgerStore.reverse(@partner, reversal_request(redeem))
      :ok
    end

    test "[BE_6_12] finds no discrepancy in a ledger built by the domain operations" do
      assert LedgerStore.reconcile() == {:ok, []}
    end

    test "[BE_6_12] reports a member balance that differs from its entries", ctx do
      %{rows: [[account_id, public_id]]} =
        Repo.query!("SELECT id, public_id FROM ledger.accounts WHERE wallet_id = $1", [
          ctx.wallet_id
        ])

      Repo.query!("UPDATE ledger.accounts SET balance = 500 WHERE id = $1", [account_id])

      assert LedgerStore.reconcile() ==
               {:ok,
                [
                  %Discrepancy{
                    kind: :balance_mismatch,
                    subject_id: Ecto.UUID.load!(public_id),
                    currency: "ACME",
                    expected: 100,
                    actual: 500
                  }
                ]}
    end

    test "[BE_6_12] reports a transaction whose entries do not sum to zero", ctx do
      transaction_id = insert_transaction!("broken")
      insert_entry!(transaction_id, ctx.issuance, -40)
      insert_entry!(transaction_id, ctx.redemption, 30)

      %{rows: [[public_id]]} =
        Repo.query!("SELECT public_id FROM ledger.transactions WHERE id = $1", [transaction_id])

      assert LedgerStore.reconcile() ==
               {:ok,
                [
                  %Discrepancy{
                    kind: :unbalanced_transaction,
                    subject_id: Ecto.UUID.load!(public_id),
                    currency: "ACME",
                    expected: 0,
                    actual: -10
                  }
                ]}
    end
  end

  describe "fetch_transaction/1" do
    test "[BE_6_13] fetches a transaction with its entries, accounts, programs, and wallets",
         ctx do
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))

      assert {:ok, %Transaction{} = fetched} =
               LedgerStore.fetch_transaction(@partner, earn.public_id)

      assert fetched.public_id == earn.public_id

      assert [%Entry{amount: -100, account: issuance}, %Entry{amount: 100, account: member}] =
               fetched.entries

      assert {issuance.program.currency, issuance.wallet} == {"ACME", nil}
      assert {member.balance, member.wallet.public_id} == {100, ctx.wallet}
    end

    test "[BE_6_13] returns the current balance when a retry answers with the transaction",
         ctx do
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, _redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))

      assert {:ok, %Transaction{entries: [_issuance, %Entry{account: %{balance: 70}}]}} =
               LedgerStore.earn(@partner, request(ctx))
    end

    test "[BE_6_13] returns not found for an unknown public id" do
      assert LedgerStore.fetch_transaction(@partner, Ecto.UUID.generate()) == {:error, :not_found}
    end
  end

  describe "list_transactions/2" do
    setup ctx do
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      {:ok, reversal} = LedgerStore.reverse(@partner, reversal_request(redeem))
      %{ids: Enum.map([reversal, redeem, earn], & &1.public_id)}
    end

    test "[BE_6_14] lists a wallet's transactions newest first with the total", ctx do
      {:ok, page} = Page.new(%{})

      assert {:ok, %{entries: transactions, total: 3}} =
               LedgerStore.list_transactions(@partner, ctx.wallet, page)

      assert Enum.map(transactions, & &1.public_id) == ctx.ids
      assert [%Transaction{entries: [_, %Entry{account: %{balance: 100}}]} | _] = transactions
    end

    test "[BE_6_14] returns the requested page", ctx do
      {:ok, page} = Page.new(%{number: 2, size: 2})

      assert {:ok, %{entries: [last], total: 3}} =
               LedgerStore.list_transactions(@partner, ctx.wallet, page)

      assert last.public_id == List.last(ctx.ids)
    end

    test "[BE_6_14] lists only the wallet's own transactions" do
      other_wallet = insert_wallet!(insert_member!("grace.t11@example.com"))

      %{rows: [[public_id]]} =
        Repo.query!("SELECT public_id FROM ledger.wallets WHERE id = $1", [other_wallet])

      {:ok, page} = Page.new(%{})

      assert LedgerStore.list_transactions(@partner, Ecto.UUID.load!(public_id), page) ==
               {:ok, %{entries: [], total: 0}}
    end

    test "[BE_6_14] returns not found for an unknown wallet" do
      {:ok, page} = Page.new(%{})

      assert LedgerStore.list_transactions(@partner, Ecto.UUID.generate(), page) ==
               {:error, :not_found}
    end
  end

  describe "the partner's scope" do
    setup ctx do
      other = insert_partner!("Other partner")
      program_id = insert_program!("OTHER", other)
      insert_system_account!(program_id, "issuance")
      insert_system_account!(program_id, "redemption")
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))
      Map.merge(ctx, %{other: other, earn: earn})
    end

    test "[BE_7_6] earns and redeems only in the partner's programs", ctx do
      assert {:error, :program_not_found} =
               LedgerStore.earn(ctx.other, request(ctx, %{idempotency_key: "order-43"}))

      assert {:error, :program_not_found} =
               LedgerStore.redeem(ctx.other, redeem_request(ctx, %{}))

      assert {:ok, _earn} =
               LedgerStore.earn(
                 ctx.other,
                 request(ctx, %{currency: "OTHER", idempotency_key: "order-44"})
               )
    end

    test "[BE_7_6] reverses and fetches only the partner's transactions", ctx do
      {:ok, request} =
        ReversalRequest.validate(%{
          transaction_id: ctx.earn.public_id,
          reason: "refund",
          idempotency_key: "refund-1"
        })

      assert {:error, :transaction_not_found} = LedgerStore.reverse(ctx.other, request)
      assert {:error, :not_found} = LedgerStore.fetch_transaction(ctx.other, ctx.earn.public_id)
      assert {:ok, _found} = LedgerStore.fetch_transaction(@partner, ctx.earn.public_id)
    end

    test "[BE_7_6] lists only the transactions of the partner's programs", ctx do
      {:ok, other_earn} =
        LedgerStore.earn(
          ctx.other,
          request(ctx, %{currency: "OTHER", idempotency_key: "order-44"})
        )

      {:ok, page} = Page.new(%{})

      assert {:ok, %{entries: [own], total: 1}} =
               LedgerStore.list_transactions(@partner, ctx.wallet, page)

      assert own.id == ctx.earn.id

      assert {:ok, %{entries: [theirs], total: 1}} =
               LedgerStore.list_transactions(ctx.other, ctx.wallet, page)

      assert theirs.id == other_earn.id
    end
  end

  describe "the partner's activity" do
    test "[BE_7_11] sums the net points earned, redeemed, and outstanding per program", ctx do
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))

      {:ok, _second} =
        LedgerStore.earn(@partner, request(ctx, %{amount: 40, idempotency_key: "o-2"}))

      {:ok, _redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      {:ok, _reversal} = LedgerStore.reverse(@partner, reversal_request(earn))

      assert [%{program: %{currency: "ACME"}} = acme] =
               @partner
               |> LedgerStore.totals_by_program()
               |> Enum.filter(&(&1.program.currency == "ACME"))

      assert Map.take(acme, [:earned, :redeemed, :outstanding]) ==
               %{earned: 40, redeemed: 30, outstanding: 10}
    end

    test "[BE_7_11] gives zero totals to a program without movements" do
      assert [%{earned: 0, redeemed: 0, outstanding: 0}] =
               @partner
               |> LedgerStore.totals_by_program()
               |> Enum.filter(&(&1.program.currency == "ACME"))
    end

    test "[BE_7_11] leaves out the activity of other partners", ctx do
      other = insert_partner!("Activity Globex")
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))

      assert LedgerStore.totals_by_program(other) == []
    end
  end

  test "[BE_7_17] records who moved and who reversed the points", ctx do
    user = insert_user!("grace.t11@example.com")
    key = insert_api_key!()

    {:ok, earn} = LedgerStore.earn(@partner, %{request(ctx) | acted_by_user_id: user})
    assert {earn.acted_by_user_id, earn.acted_by_api_key_id} == {user, nil}

    {:ok, reversal_request} =
      ReversalRequest.validate(%{
        transaction_id: earn.public_id,
        reason: "refund",
        idempotency_key: "undo-actor"
      })

    {:ok, reversal} =
      LedgerStore.reverse(@partner, %{reversal_request | acted_by_api_key_id: key})

    assert {reversal.acted_by_user_id, reversal.acted_by_api_key_id} == {nil, key}

    assert {:ok, %{acted_by_user_id: ^user}} =
             LedgerStore.fetch_transaction(@partner, earn.public_id)
  end

  test "[BE_7_17] the database refuses a transaction recorded by both a user and a key" do
    user = insert_user!("grace.t11@example.com")
    key = insert_api_key!()

    assert error_code(
             "INSERT INTO ledger.transactions (public_id, type, idempotency_key, request_fingerprint, " <>
               "acted_by_user_id, acted_by_api_key_id, inserted_at) " <>
               "VALUES (gen_random_uuid(), 'earn', 'both', '\\x00', $1, $2, now())",
             [Ecto.UUID.dump!(user), Ecto.UUID.dump!(key)]
           ) == :check_violation
  end

  test "[BE_7_18] sums the net points of every program of every partner", ctx do
    other = insert_partner!("Platform Globex")
    globex = insert_program!("GLOB", other)
    insert_system_account!(globex, "issuance")
    insert_system_account!(globex, "redemption")
    {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))

    totals = Map.new(OverviewStore.platform_totals(), &{&1.program.currency, &1})

    assert %{program: %{partner_id: @partner}, earned: 100, outstanding: 100} = totals["ACME"]
    assert %{program: %{partner_id: ^other}, earned: 0, redeemed: 0} = totals["GLOB"]
    assert Map.has_key?(totals, "DEMO")
  end

  describe "list_partner_transactions/2" do
    test "[BE_7_26] lists every transaction of the partner newest first, a page at a time", ctx do
      {:ok, earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, redeem} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      {:ok, reversal} = LedgerStore.reverse(@partner, reversal_request(redeem))
      {:ok, page} = Page.new(%{number: 1, size: 2})

      assert {:ok, %{entries: [first, second], total: 3}} =
               LedgerStore.list_partner_transactions(@partner, page)

      assert [first.id, second.id] == [reversal.id, redeem.id]
      assert %Transaction{entries: [%Entry{account: %{program: %{}, wallet: _}} | _]} = first

      {:ok, page} = Page.new(%{number: 2, size: 2})

      assert {:ok, %{entries: [last], total: 3}} =
               LedgerStore.list_partner_transactions(@partner, page)

      assert last.id == earn.id
    end

    test "[BE_7_26] leaves out the transactions of other partners", ctx do
      other = insert_partner!("Transactions Globex")
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, page} = Page.new(%{})

      assert LedgerStore.list_partner_transactions(other, page) == {:ok, %{entries: [], total: 0}}
    end
  end

  describe "redeem/1 retried with its idempotency key" do
    setup ctx do
      {:ok, _earn} = LedgerStore.earn(@partner, request(ctx))
      {:ok, original} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      %{original: original}
    end

    test "[BE_11_40] rejects a retry with another amount, changing nothing", ctx do
      assert LedgerStore.redeem(@partner, redeem_request(ctx, %{amount: 40})) ==
               {:error, :idempotency_key_reused}

      assert member_balance(ctx.wallet_id) == [[70]]
      assert count("ledger.transactions WHERE type = 'redeem'") == 1
      assert count("ledger.entries") == 4
    end

    test "[BE_11_40] still returns the original redemption for an exact retry", ctx do
      assert {:ok, %Transaction{id: id}} = LedgerStore.redeem(@partner, redeem_request(ctx, %{}))
      assert id == ctx.original.id
      assert member_balance(ctx.wallet_id) == [[70]]
    end

    test "[BE_11_40] redeems on a retry with the key of a redemption refused for its balance",
         ctx do
      refused = %{amount: 71, idempotency_key: "discount-8"}

      assert LedgerStore.redeem(@partner, redeem_request(ctx, refused)) ==
               {:error, :insufficient_balance}

      assert {:ok, %Transaction{type: :redeem}} =
               LedgerStore.redeem(@partner, redeem_request(ctx, %{refused | amount: 70}))

      assert member_balance(ctx.wallet_id) == [[0]]
    end
  end
end
