defmodule LoyaltyEngine.Ledger.ReversalRequestTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Ledger.ReversalRequest

  @transaction_id "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"

  defp attrs(overrides \\ %{}) do
    Map.merge(
      %{transaction_id: @transaction_id, reason: "refund", idempotency_key: "undo-42"},
      overrides
    )
  end

  test "[BE_6_10] validates a reversal request and fingerprints it with SHA-256" do
    assert {:ok, %ReversalRequest{reason: "refund", request_fingerprint: fingerprint}} =
             ReversalRequest.validate(attrs(%{external_reference: "refund-9"}))

    assert byte_size(fingerprint) == 32
  end

  test "[BE_6_10] requires the transaction, the reason, and the idempotency key" do
    assert ReversalRequest.validate(%{}) ==
             {:error, %{transaction_id: :required, reason: :required, idempotency_key: :required}}
  end

  test "[BE_6_10] rejects an invalid idempotency key or a too long external reference" do
    assert ReversalRequest.validate(attrs(%{idempotency_key: "clé"})) ==
             {:error, %{idempotency_key: :invalid_format}}

    assert ReversalRequest.validate(attrs(%{external_reference: String.duplicate("r", 256)})) ==
             {:error, %{external_reference: :too_long}}
  end

  test "[BE_6_10] fingerprints the same request alike, whatever the key or the id's case" do
    {:ok, first} = ReversalRequest.validate(attrs())

    {:ok, retry} =
      ReversalRequest.validate(
        attrs(%{idempotency_key: "other", transaction_id: String.upcase(@transaction_id)})
      )

    assert first.request_fingerprint == retry.request_fingerprint

    for change <- [
          %{reason: "fraud"},
          %{transaction_id: "7a2e6d8b-9f1d-4b8c-8e4f-1b2c3d4e5f60"},
          %{external_reference: "refund-9"}
        ] do
      {:ok, other} = ReversalRequest.validate(attrs(change))
      refute other.request_fingerprint == first.request_fingerprint, inspect(change)
    end
  end

  test "[BE_6_10] reports a transaction id that is not a UUID as not found" do
    assert ReversalRequest.parse(attrs(%{transaction_id: "42"})) ==
             {:error, :transaction_not_found}

    assert ReversalRequest.parse(attrs(%{reason: nil})) ==
             {:error, {:invalid, %{reason: :required}}}
  end

  test "[BE_6_17] counts the external reference in code points and rejects NUL characters" do
    assert ReversalRequest.validate(
             attrs(%{external_reference: String.duplicate("e\u0301", 128)})
           ) ==
             {:error, %{external_reference: :too_long}}

    assert ReversalRequest.validate(attrs(%{external_reference: <<0>>, reason: "re\0fund"})) ==
             {:error, %{external_reference: :invalid_format, reason: :invalid_format}}
  end
end
