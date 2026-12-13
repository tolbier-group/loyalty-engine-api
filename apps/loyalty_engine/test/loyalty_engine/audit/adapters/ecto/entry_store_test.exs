defmodule LoyaltyEngine.Audit.Adapters.Ecto.EntryStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Infrastructure.Repo

  @demo "00000000-0000-4000-8000-000000000001"

  defp entry(action, partner_id, subject_id \\ Ecto.UUID.generate()) do
    %Entry{
      action: action,
      actor_type: :user,
      actor_id: Ecto.UUID.generate(),
      actor_label: "ada.t01@example.com",
      partner_id: partner_id,
      subject_type: :transaction,
      subject_id: subject_id
    }
  end

  defp page(number, size), do: %Page{number: number, size: size}

  test "[BE_7_21] lists the entries newest first, a page at a time, and filters them by partner" do
    :ok = EntryStore.insert_entry(entry(:points_earned, @demo))
    :ok = EntryStore.insert_entry(entry(:personal_token_created, nil))
    :ok = EntryStore.insert_entry(entry(:points_redeemed, @demo))

    assert %{
             entries: [%Entry{action: :points_redeemed}, %Entry{action: :personal_token_created}],
             total: 3
           } =
             EntryStore.list_entries(page(1, 2), %{})

    assert %{entries: [%Entry{action: :points_earned}], total: 3} =
             EntryStore.list_entries(page(2, 2), %{})

    assert %{
             entries: [%Entry{action: :points_redeemed}, %Entry{action: :points_earned}],
             total: 2
           } =
             EntryStore.list_entries(page(1, 10), %{partner_id: @demo})
  end

  test "[BE_7_21] records an action on a subject for a partner once, so a retried request adds nothing" do
    subject_id = Ecto.UUID.generate()
    :ok = EntryStore.insert_entry(entry(:points_earned, @demo, subject_id))
    :ok = EntryStore.insert_entry(entry(:points_earned, @demo, subject_id))
    :ok = EntryStore.insert_entry(entry(:transaction_reversed, @demo, subject_id))

    assert %{total: 2} = EntryStore.list_entries(page(1, 10), %{})
  end

  test "[BE_7_21] keeps the log append-only: the database rejects updates and deletes" do
    :ok = EntryStore.insert_entry(entry(:points_earned, @demo))

    assert_raise Postgrex.Error, ~r/append-only/, fn ->
      Repo.update_all(Entry, set: [actor_label: "mallory.t01@example.com"])
    end

    assert_raise Postgrex.Error, ~r/append-only/, fn -> Repo.delete_all(Entry) end
  end

  test "[BE_7_23] keeps an entry's details" do
    details = %{"member" => %{"email" => "ada.t01@example.com"}, "amount" => 50}
    :ok = EntryStore.insert_entry(%{entry(:points_earned, @demo) | details: details})

    assert %{entries: [%Entry{details: ^details}]} = EntryStore.list_entries(page(1, 1), %{})
  end
end
