defmodule LoyaltyEngine.Ledger.TransactionTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Ledger.Transaction

  @fingerprint :crypto.hash(:sha256, "request")

  defp attrs(overrides \\ %{}) do
    Map.merge(
      %{
        type: :earn,
        idempotency_key: "key-1",
        request_fingerprint: @fingerprint,
        entries: [
          %{account_id: 1, currency: "ACME", amount: -100},
          %{account_id: 2, currency: "ACME", amount: 100}
        ]
      },
      overrides
    )
  end

  defp errors(attrs) do
    attrs
    |> Transaction.record_changeset()
    |> Ecto.Changeset.traverse_errors(fn {message, _opts} -> message end)
  end

  test "[BE_6_7] accepts a transaction whose entries sum to zero" do
    changeset = Transaction.record_changeset(attrs())

    assert changeset.valid?
    assert length(Ecto.Changeset.get_assoc(changeset, :entries)) == 2
  end

  test "[BE_6_7] requires the type, the idempotency key, the fingerprint, and the entries" do
    assert %{
             type: ["can't be blank"],
             idempotency_key: ["can't be blank"],
             request_fingerprint: ["can't be blank"],
             entries: ["can't be blank"]
           } = errors(%{})
  end

  test "[BE_6_7] rejects an unknown type" do
    assert %{type: ["is invalid"]} = errors(attrs(%{type: :bonus}))
  end

  for key <- [String.duplicate("k", 256), "clé"] do
    test "[BE_6_7] rejects #{inspect(String.slice(key, 0, 10))} as idempotency key" do
      assert %{idempotency_key: [_message]} = errors(attrs(%{idempotency_key: unquote(key)}))
    end
  end

  test "[BE_6_7] rejects a fingerprint that is not a SHA-256 hash" do
    assert %{request_fingerprint: [_message]} = errors(attrs(%{request_fingerprint: <<1, 2>>}))
  end

  test "[BE_6_7] rejects an external reference longer than 255 characters" do
    assert %{external_reference: [_message]} =
             errors(attrs(%{external_reference: String.duplicate("r", 256)}))
  end

  test "[BE_6_7] requires a reversal, and only a reversal, to reverse a transaction" do
    assert %{reverses_id: ["can't be blank"]} = errors(attrs(%{type: :reversal}))

    assert %{reverses_id: ["must be blank unless the transaction is a reversal"]} =
             errors(attrs(%{reverses_id: 7}))
  end

  test "[BE_6_7] rejects an entry without an amount, or with a zero or non-integer amount" do
    for amount <- [nil, 0, 1.5] do
      entries = [%{account_id: 1, currency: "ACME", amount: amount}]

      assert %{entries: [%{amount: [_message]}]} = errors(attrs(%{entries: entries}))
    end
  end

  test "[BE_6_7] rejects entries that do not sum to zero" do
    entries = [
      %{account_id: 1, currency: "ACME", amount: -100},
      %{account_id: 2, currency: "ACME", amount: 90}
    ]

    assert %{entries: ["must sum to zero per currency"]} = errors(attrs(%{entries: entries}))
  end

  test "[BE_6_7] rejects entries that sum to zero only across currencies" do
    entries = [
      %{account_id: 1, currency: "ACME", amount: -100},
      %{account_id: 2, currency: "BETA", amount: 100}
    ]

    assert %{entries: ["must sum to zero per currency"]} = errors(attrs(%{entries: entries}))
  end

  test "[BE_6_7] accepts entries that sum to zero in each currency" do
    entries = [
      %{account_id: 1, currency: "ACME", amount: -100},
      %{account_id: 2, currency: "ACME", amount: 100},
      %{account_id: 3, currency: "BETA", amount: -50},
      %{account_id: 4, currency: "BETA", amount: 50}
    ]

    assert Transaction.record_changeset(attrs(%{entries: entries})).valid?
  end

  test "[BE_6_10] requires a reason on a reversal, and only on a reversal" do
    assert %{reason: ["can't be blank"]} = errors(attrs(%{type: :reversal, reverses_id: 7}))

    assert %{reason: ["must be blank unless the transaction is a reversal"]} =
             errors(attrs(%{reason: "refund"}))
  end

  test "[BE_6_17] counts the external reference in code points, as the database does" do
    assert %{external_reference: [_message]} =
             errors(attrs(%{external_reference: String.duplicate("e\u0301", 128)}))
  end
end
