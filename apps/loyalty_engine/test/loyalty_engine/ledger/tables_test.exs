defmodule LoyaltyEngine.Ledger.TablesTest do
  # The ledger's database invariants, checked directly against PostgreSQL, so
  # they hold for any writer, not only for the domain's changesets (D24, D27,
  # D28).
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Ledger.Transaction

  setup do
    wallet_id = "ada.t13@example.com" |> insert_member!() |> insert_wallet!()
    program_id = insert_program!("ACME")

    %{
      wallet_id: wallet_id,
      program_id: program_id,
      member_account: insert_member_account!(program_id, wallet_id),
      issuance: insert_system_account!(program_id, "issuance")
    }
  end

  test "[BE_6_7] the migrations create the demo program with its system accounts" do
    %{rows: rows} =
      Repo.query!(
        "SELECT a.kind FROM ledger.accounts a JOIN ledger.programs p ON p.id = a.program_id " <>
          "WHERE p.currency = 'DEMO' ORDER BY a.kind"
      )

    assert rows == [["issuance"], ["redemption"]]
  end

  describe "accounts" do
    test "[BE_6_7] reject a negative member balance", ctx do
      assert error_code("UPDATE ledger.accounts SET balance = -1 WHERE id = $1", [
               ctx.member_account
             ]) ==
               :check_violation
    end

    test "[BE_6_7] reject a member account without a wallet or a balance", ctx do
      sql =
        "INSERT INTO ledger.accounts (public_id, program_id, kind, wallet_id, balance, inserted_at, updated_at) " <>
          "VALUES (gen_random_uuid(), $1, 'member', $2, $3, now(), now())"

      assert error_code(sql, [ctx.program_id, nil, 0]) == :check_violation
      assert error_code(sql, [ctx.program_id, ctx.wallet_id, nil]) == :check_violation
    end

    test "[BE_6_7] reject a system account with a wallet or a balance", ctx do
      sql =
        "INSERT INTO ledger.accounts (public_id, program_id, kind, wallet_id, balance, inserted_at, updated_at) " <>
          "VALUES (gen_random_uuid(), $1, 'redemption', $2, $3, now(), now())"

      assert error_code(sql, [ctx.program_id, ctx.wallet_id, nil]) == :check_violation
      assert error_code(sql, [ctx.program_id, nil, 0]) == :check_violation
    end

    test "[BE_6_7] reject an unknown kind", ctx do
      assert error_code(
               "INSERT INTO ledger.accounts (public_id, program_id, kind, inserted_at, updated_at) " <>
                 "VALUES (gen_random_uuid(), $1, 'bonus', now(), now())",
               [ctx.program_id]
             ) == :check_violation
    end

    test "[BE_6_7] allow one member account per wallet and program", ctx do
      assert error_code(
               "INSERT INTO ledger.accounts (public_id, program_id, kind, wallet_id, balance, inserted_at, updated_at) " <>
                 "VALUES (gen_random_uuid(), $1, 'member', $2, 0, now(), now())",
               [ctx.program_id, ctx.wallet_id]
             ) == :unique_violation
    end

    test "[BE_6_7] allow one system account per program and kind", ctx do
      assert error_code(
               "INSERT INTO ledger.accounts (public_id, program_id, kind, inserted_at, updated_at) " <>
                 "VALUES (gen_random_uuid(), $1, 'issuance', now(), now())",
               [ctx.program_id]
             ) == :unique_violation
    end
  end

  describe "transactions" do
    test "[BE_6_7] reject an unknown type" do
      assert error_code(insert_transaction_sql(), ["bonus", "key-1", fingerprint(), nil]) ==
               :check_violation
    end

    test "[BE_6_7] reject a reused idempotency key" do
      insert_transaction!("key-1")

      assert error_code(insert_transaction_sql(), ["earn", "key-1", fingerprint(), nil]) ==
               :unique_violation
    end

    test "[BE_6_7] reject an idempotency key that is empty, too long, or not printable ASCII" do
      for key <- ["", String.duplicate("k", 256), "clé"] do
        assert error_code(insert_transaction_sql(), ["earn", key, fingerprint(), nil]) ==
                 :check_violation
      end
    end

    test "[BE_6_7] reject a fingerprint that is not a SHA-256 hash" do
      assert error_code(insert_transaction_sql(), ["earn", "key-1", <<1, 2, 3>>, nil]) ==
               :check_violation
    end

    test "[BE_6_7] require a reversal, and only a reversal, to reverse a transaction" do
      original = insert_transaction!("key-1")

      assert error_code(insert_transaction_sql(), ["reversal", "key-2", fingerprint(), nil]) ==
               :check_violation

      assert error_code(insert_transaction_sql(), ["earn", "key-2", fingerprint(), original]) ==
               :check_violation
    end

    test "[BE_6_7] reverse a transaction at most once" do
      original = insert_transaction!("key-1")
      insert_transaction!("key-2", "reversal", original)

      assert error_code(insert_transaction_sql(), ["reversal", "key-3", fingerprint(), original]) ==
               :unique_violation
    end
  end

  describe "entries" do
    test "[BE_6_7] reject a zero amount", ctx do
      transaction = insert_transaction!("key-1")

      assert error_code(insert_entry_sql(), [transaction, ctx.member_account, 0]) ==
               :check_violation
    end

    test "[BE_6_7] accept a transaction whose entries sum to zero", ctx do
      assert error_code_at_commit(fn ->
               transaction = insert_transaction!("key-1")
               insert_entry!(transaction, ctx.issuance, -100)
               insert_entry!(transaction, ctx.member_account, 100)
             end) == :accepted
    end

    test "[BE_6_7] reject at commit a transaction whose entries do not sum to zero", ctx do
      assert error_code_at_commit(fn ->
               transaction = insert_transaction!("key-1")
               insert_entry!(transaction, ctx.issuance, -100)
               insert_entry!(transaction, ctx.member_account, 90)
             end) == :check_violation
    end

    test "[BE_6_7] reject at commit a transaction that balances only across currencies", ctx do
      other_program = insert_program!("BETA")
      other_account = insert_member_account!(other_program, ctx.wallet_id)

      assert error_code_at_commit(fn ->
               transaction = insert_transaction!("key-1")
               insert_entry!(transaction, ctx.issuance, -100)
               insert_entry!(transaction, other_account, 100)
             end) == :check_violation
    end

    test "[BE_6_7] accept a transaction that sums to zero in each of its currencies", ctx do
      other_program = insert_program!("BETA")
      other_issuance = insert_system_account!(other_program, "issuance")
      other_account = insert_member_account!(other_program, ctx.wallet_id)

      assert error_code_at_commit(fn ->
               transaction = insert_transaction!("key-1")
               insert_entry!(transaction, ctx.issuance, -100)
               insert_entry!(transaction, ctx.member_account, 100)
               insert_entry!(transaction, other_issuance, -50)
               insert_entry!(transaction, other_account, 50)
             end) == :accepted
    end

    test "[BE_6_7] reject at commit a transaction without entries" do
      assert error_code_at_commit(fn -> insert_transaction!("key-1") end) == :check_violation
    end
  end

  describe "immutability" do
    setup ctx do
      transaction = insert_transaction!("key-1")
      insert_entry!(transaction, ctx.issuance, -100)
      entry = insert_entry!(transaction, ctx.member_account, 100)

      %{transaction: transaction, entry: entry}
    end

    test "[BE_6_7] reject updating or deleting a transaction", ctx do
      assert error_code("UPDATE ledger.transactions SET type = 'redeem' WHERE id = $1", [
               ctx.transaction
             ]) ==
               :restrict_violation

      assert error_code("DELETE FROM ledger.transactions WHERE id = $1", [ctx.transaction]) ==
               :restrict_violation
    end

    test "[BE_6_7] reject updating or deleting an entry", ctx do
      assert error_code("UPDATE ledger.entries SET amount = 1 WHERE id = $1", [ctx.entry]) ==
               :restrict_violation

      assert error_code("DELETE FROM ledger.entries WHERE id = $1", [ctx.entry]) ==
               :restrict_violation
    end
  end

  describe "reversal reasons" do
    test "[BE_6_10] the migrations create the catalog of reversal reasons" do
      %{rows: rows} = Repo.query!("SELECT code FROM ledger.reversal_reasons ORDER BY code")

      assert List.flatten(rows) ==
               ["correction", "fraud", "other", "refund", "reward_not_delivered"]
    end

    test "[BE_6_10] require a reason on a reversal, and only on a reversal" do
      original = insert_transaction!("key-1")

      sql =
        "INSERT INTO ledger.transactions " <>
          "(public_id, type, idempotency_key, request_fingerprint, reverses_id, reason, inserted_at) " <>
          "VALUES (gen_random_uuid(), $1, $2, $3, $4, $5, now())"

      assert error_code(sql, ["reversal", "key-2", fingerprint(), original, nil]) ==
               :check_violation

      assert error_code(sql, ["earn", "key-2", fingerprint(), nil, "refund"]) == :check_violation

      assert error_code(sql, ["reversal", "key-2", fingerprint(), original, "whim"]) ==
               :foreign_key_violation
    end
  end

  describe "Transaction.record_changeset/1" do
    test "[BE_6_7] inserts a transaction with its entries", ctx do
      assert {:ok, %Transaction{entries: [_issuance, _member]}} =
               ctx |> earn_attrs("key-1") |> Transaction.record_changeset() |> Repo.insert()

      assert count("ledger.transactions") == 1
      assert count("ledger.entries") == 2
    end

    test "[BE_6_7] turns a reused idempotency key into a changeset error", ctx do
      {:ok, _transaction} =
        ctx |> earn_attrs("key-1") |> Transaction.record_changeset() |> Repo.insert()

      assert {:error, changeset} =
               ctx |> earn_attrs("key-1") |> Transaction.record_changeset() |> Repo.insert()

      assert %{idempotency_key: ["has already been taken"]} = errors_on(changeset)
    end
  end

  defp earn_attrs(ctx, key) do
    %{
      type: :earn,
      idempotency_key: key,
      request_fingerprint: fingerprint(),
      entries: [
        %{account_id: ctx.issuance, currency: "ACME", amount: -100},
        %{account_id: ctx.member_account, currency: "ACME", amount: 100}
      ]
    }
  end

  defp fingerprint, do: :crypto.hash(:sha256, "request")
end
