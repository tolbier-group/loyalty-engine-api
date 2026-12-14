defmodule LoyaltyEngine.Imports.UseCases.ApplyRowTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import ExUnit.CaptureLog
  import Ecto.Query, only: [from: 2]
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import Mox

  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Bridges.LedgerMembers
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Imports.UseCases.ApplyRow
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.MemberDirectoryMock
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.QueryLog
  alias LoyaltyEngine.SqlConstraints

  setup :verify_on_exit!

  @importer {:user, "0b6f8a8e-2c1d-4f5e-9a7b-3c4d5e6f7a8b", "ada@example.com"}

  # The doubles that notify an enrolment and a movement have no stub, so a
  # notice fails its row.
  setup do
    for adapter <- [
          MemberStore,
          WalletStore,
          LedgerStore,
          LedgerMembers,
          PartnerStore,
          EntryStore
        ],
        do: stub_with_adapter(adapter)

    :ok
  end

  defp apply_customer(reference, data) do
    ApplyRow.call(%Row{
      id: 1,
      import: Import.new(Partners.demo_partner_id(), @importer, 1),
      record: :customer,
      customer_reference: reference,
      data: data
    })
  end

  defp ada(changes \\ %{}),
    do:
      apply_customer(
        "C-1",
        Map.merge(%{"name" => "Ada", "email" => "ada.t09@example.com"}, changes)
      )

  defp enrolments do
    {:ok, %{entries: entries}} = Members.list_members(Partners.demo_partner_id(), %{})
    Enum.map(entries, &{&1.customer_reference, &1.name, &1.member.email})
  end

  test "[BE_10_3] enrols an unknown customer with their wallet, once" do
    assert ada() == :applied
    assert ada() == :applied

    assert enrolments() == [{"C-1", "Ada", "ada.t09@example.com"}]
    assert SqlConstraints.count("ledger.wallets") == 1
  end

  test "[BE_10_3] changes only the name of a known customer" do
    :applied = ada()

    assert ada(%{"name" => "Ada Lovelace", "email" => " ADA.t09@example.com "}) == :applied
    assert enrolments() == [{"C-1", "Ada Lovelace", "ada.t09@example.com"}]
  end

  test "[BE_10_3] a missing or blank name or email changes nothing of a known customer" do
    :applied = ada()

    for blank <- [nil, " "] do
      assert ada(%{"name" => blank, "email" => blank}) == :applied
    end

    assert enrolments() == [{"C-1", "Ada", "ada.t09@example.com"}]
  end

  test "[BE_10_3] fails a known customer with another email, and keeps their name" do
    :applied = ada()

    assert ada(%{"name" => "Eve", "email" => "eve.t09@example.com"}) ==
             {:failed, "email_mismatch"}

    assert enrolments() == [{"C-1", "Ada", "ada.t09@example.com"}]
  end

  test "[BE_10_3] fails a customer whose email another reference of the partner has" do
    :applied = ada()

    assert apply_customer("C-2", %{"name" => "Ada", "email" => "ada.t09@example.com"}) ==
             {:failed, "already_enrolled"}
  end

  test "[BE_10_3] fails a customer with invalid data, naming the first field" do
    assert ada(%{"name" => nil, "email" => nil}) == {:failed, "name_required"}
    assert ada(%{"email" => nil}) == {:failed, "email_required"}
    assert ada(%{"email" => "nope"}) == {:failed, "email_invalid_format"}

    assert apply_customer(String.duplicate("x", 101), %{
             "name" => "Ada",
             "email" => "ada.t09@example.com"
           }) == {:failed, "customer_reference_too_long"}

    :applied = ada()
    assert ada(%{"name" => String.duplicate("x", 101)}) == {:failed, "name_too_long"}
  end

  test "[BE_10_3] tries an unexpected error three times, and then fails the row" do
    expect(MemberDirectoryMock, :fetch_enrolment_by_reference, 3, fn _partner, _reference ->
      raise "boom"
    end)

    assert capture_log(fn -> assert ada() == {:failed, "internal_error"} end) =~ "boom"
  end

  test "[BE_10_3] applies a row whose unexpected error does not repeat" do
    expect(MemberDirectoryMock, :fetch_enrolment_by_reference, fn _partner, _reference ->
      raise "boom"
    end)

    # An expectation drops the stub set before it.
    stub_with_adapter(MemberStore)

    assert capture_log(fn -> assert ada() == :applied end) =~ "boom"
  end

  test "[BE_10_9] waits for an unavailable database, however long, instead of failing the row" do
    expect(MemberDirectoryMock, :fetch_enrolment_by_reference, 4, fn _partner, _reference ->
      raise DBConnection.ConnectionError, "connection refused"
    end)

    # An expectation drops the stub set before it.
    stub_with_adapter(MemberStore)

    assert capture_log(fn -> assert ada() == :applied end) =~ "connection refused"
  end

  # A customer to move the points of, and the user who imports the operation.
  defp with_operation(_context) do
    :applied = ada()

    %{
      user: SqlConstraints.insert_user!("importer.t09@example.com"),
      data: %{
        "operation_id" => "op-1",
        "type" => "earn",
        "currency" => "DEMO",
        "amount" => 100,
        "external_reference" => "order-7"
      }
    }
  end

  describe "an operation" do
    setup :with_operation

    defp apply_operation(context, changes \\ %{}, reference \\ "C-1", actor \\ nil) do
      ApplyRow.call(%Row{
        id: 2,
        import:
          Import.new(
            Partners.demo_partner_id(),
            actor || {:user, context.user, "ada@example.com"},
            1
          ),
        record: :operation,
        customer_reference: reference,
        data: Map.merge(context.data, changes)
      })
    end

    test "[BE_10_4] moves the customer's points as the actor of the import, notifying nothing",
         context do
      assert {:applied, id} = apply_operation(context)

      user = context.user
      partner = Partners.demo_partner_id()

      assert {:ok,
              %{
                type: :earn,
                idempotency_key: key,
                external_reference: "order-7",
                acted_by_user_id: ^user,
                acted_by_api_key_id: nil
              }} = Ledger.fetch_transaction(partner, id)

      assert key == "import:#{partner}:op-1"

      assert {:applied, redemption} =
               apply_operation(context, %{"operation_id" => "op-2", "type" => "redeem"})

      assert {:ok, %{type: :redeem}} = Ledger.fetch_transaction(partner, redemption)
    end

    test "[BE_10_4] records the API key that uploaded the file", context do
      key = SqlConstraints.insert_api_key!()

      assert {:applied, id} = apply_operation(context, %{}, "C-1", {:api_key, key, "Till"})

      assert {:ok, %{acted_by_user_id: nil, acted_by_api_key_id: ^key}} =
               Ledger.fetch_transaction(Partners.demo_partner_id(), id)
    end

    test "[BE_10_4] applied again gives its first transaction", context do
      assert {:applied, id} = apply_operation(context)
      assert apply_operation(context) == {:applied, id}
      assert SqlConstraints.count("ledger.transactions") == 1
    end

    test "[BE_10_4] fails when its id was another operation's", context do
      {:applied, _id} = apply_operation(context)

      assert apply_operation(context, %{"amount" => 5}) == {:failed, "idempotency_key_reused"}
    end

    test "[BE_10_4] fails on a customer the partner does not have", context do
      assert apply_operation(context, %{}, "C-9") == {:failed, "unknown_customer"}
    end

    test "[BE_10_4] fails with the reason the ledger rejects it", context do
      for {changes, reason} <- [
            {%{"type" => "redeem"}, "insufficient_balance"},
            {%{"currency" => "NOPE"}, "program_not_found"},
            {%{"amount" => 0}, "amount_not_positive"},
            {%{"amount" => 10 ** 30}, "amount_too_large"},
            {%{"external_reference" => String.duplicate("x", 256)}, "external_reference_too_long"}
          ] do
        assert apply_operation(context, changes) == {:failed, reason}
      end
    end
  end

  test "[BE_11_27] records the customers it enrols and renames as the import's actor" do
    :applied = ada()
    :applied = ada(%{"name" => "Ada Lovelace"})
    :applied = ada(%{"name" => "Ada Lovelace"})

    {:ok, %{member: %{public_id: member_id}}} =
      Members.fetch_member_by_reference(Partners.demo_partner_id(), "C-1")

    actions =
      Repo.all(
        from e in Entry,
          where:
            e.partner_id == ^Partners.demo_partner_id() and e.actor_label == "ada@example.com",
          order_by: e.id,
          select: {e.action, e.actor_type, e.actor_id, e.details["member"]["id"]}
      )

    assert actions == [
             {:member_enrolled, :user, "0b6f8a8e-2c1d-4f5e-9a7b-3c4d5e6f7a8b", member_id},
             {:member_renamed, :user, "0b6f8a8e-2c1d-4f5e-9a7b-3c4d5e6f7a8b", member_id}
           ]
  end

  describe "the audit entry of an operation" do
    setup :with_operation

    test "[BE_11_28] records the movement as the import's actor, once when applied again",
         context do
      {:applied, id} = apply_operation(context)
      assert apply_operation(context) == {:applied, id}

      entries =
        Repo.all(
          from e in Entry,
            where: e.action == :points_earned and e.partner_id == ^Partners.demo_partner_id(),
            select: {e.actor_type, e.actor_id, e.actor_label, e.subject_id, e.details["amount"]}
        )

      assert entries == [{:user, context.user, "ada@example.com", id, 100}]
    end

    test "[BE_11_28] makes at most 18 queries, its audit entry the last before the commit",
         context do
      sources = QueryLog.sources(fn -> {:applied, _id} = apply_operation(context) end)

      # Those before the transaction that moves the points.
      assert Enum.take_while(sources, & &1) == ["enrolments", "wallets"]
      assert length(sources) <= 18

      # The last ones: the member of the entry, the entry, and the commit.
      assert Enum.take(sources, -4) == ["members", "enrolments", "entries", nil]
    end
  end
end
