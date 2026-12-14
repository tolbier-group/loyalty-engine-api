defmodule LoyaltyEngine.AuditTest do
  use LoyaltyEngine.DataCase, async: true

  # It runs the change and the record in one database transaction.
  @moduletag :integration

  import Mox

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryCatalogMock
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Infrastructure.Page

  setup :verify_on_exit!

  @user "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"
  @partner "00000000-0000-4000-8000-000000000001"
  @transaction "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a"

  test "[BE_7_21] records nothing for a rejected change, and returns its error" do
    expect(EntryRecorderMock, :insert_entry, 0, fn _entry -> :ok end)

    assert Audit.record_with(
             :points_earned,
             {:user, @user, "ada.t02@example.com"},
             fn -> {:error, :insufficient_balance} end,
             fn _result -> flunk("no entry for a rejected change") end
           ) == {:error, :insufficient_balance}
  end

  test "[BE_7_21] lists the entries a page at a time, filtered by partner" do
    expect(EntryCatalogMock, :list_entries, fn %Page{number: 2, size: 5},
                                               %{partner_id: @partner} ->
      %{entries: [], total: 6}
    end)

    assert {:ok, %{entries: [], total: 6, page: %Page{number: 2}}} =
             Audit.list_entries(%{number: 2, size: 5}, %{partner_id: @partner})
  end

  test "[BE_7_21] rejects an invalid page, and a partner id that is not a UUID matches nothing" do
    assert Audit.list_entries(%{number: 0}, %{}) == {:error, :invalid_page}

    assert {:ok, %{entries: [], total: 0}} = Audit.list_entries(%{}, %{partner_id: "acme"})
  end

  test "[BE_7_23] records who did what, for which partner, with its details and the change" do
    expect(EntryRecorderMock, :insert_entry, fn %Entry{} = entry ->
      assert %Entry{
               action: :points_earned,
               actor_type: :user,
               actor_id: @user,
               actor_label: "ada.t02@example.com",
               partner_id: @partner,
               subject_type: :transaction,
               subject_id: @transaction,
               details: %{amount: 50}
             } = entry

      :ok
    end)

    assert Audit.record_with(
             :points_earned,
             {:user, @user, "ada.t02@example.com"},
             fn -> {:ok, %{id: @transaction}} end,
             fn result -> {@partner, {:transaction, result.id}, %{amount: 50}} end
           ) == {:ok, %{id: @transaction}}
  end

  test "[BE_8_16] records an action each time it happens, under a subject id it makes" do
    test_pid = self()

    expect(EntryRecorderMock, :insert_entry, 2, fn %Entry{} = entry ->
      send(test_pid, {:subject, entry.subject_type, entry.subject_id})
      :ok
    end)

    for _ <- 1..2 do
      assert {:ok, :done} =
               Audit.record_with(
                 :webhook_event_redelivered,
                 {:user, @user, "ada.t02@example.com"},
                 fn -> {:ok, :done} end,
                 fn _result -> {@partner, {:webhook_event, :each_time}, %{}} end
               )
    end

    assert_received {:subject, :webhook_event, first}
    assert_received {:subject, :webhook_event, second}
    assert {:ok, _} = Ecto.UUID.cast(first)
    assert first != second
  end

  test "[BE_11_27] records nothing for a change that changed nothing, and returns its result" do
    expect(EntryRecorderMock, :insert_entry, 0, fn _entry -> :ok end)

    assert Audit.record_with(
             :member_renamed,
             {:system, "92869ea7-2f98-4aed-b7d7-85811bb4b1ab", "seed"},
             fn -> {:ok, :same_name} end,
             fn :same_name -> :unchanged end
           ) == {:ok, :same_name}
  end
end
