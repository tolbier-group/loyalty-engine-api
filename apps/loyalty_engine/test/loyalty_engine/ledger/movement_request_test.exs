defmodule LoyaltyEngine.Ledger.MovementRequestTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Ledger.MovementRequest

  @wallet_id "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"

  defp attrs(overrides \\ %{}) do
    Map.merge(
      %{wallet_id: @wallet_id, currency: "DEMO", amount: 100, idempotency_key: "order-42"},
      overrides
    )
  end

  test "[BE_6_8] requires the wallet, the currency, the amount, and the idempotency key" do
    assert MovementRequest.validate(:earn, %{}) ==
             {:error,
              %{
                wallet_id: :required,
                currency: :required,
                amount: :required,
                idempotency_key: :required
              }}
  end

  test "[BE_6_8] rejects an invalid idempotency key or a too long external reference" do
    assert MovementRequest.validate(:earn, attrs(%{idempotency_key: "clé"})) ==
             {:error, %{idempotency_key: :invalid_format}}

    assert MovementRequest.validate(
             :earn,
             attrs(%{external_reference: String.duplicate("r", 256)})
           ) ==
             {:error, %{external_reference: :too_long}}
  end

  for type <- [:earn, :redeem] do
    test "[BE_6_9] validates a #{type} request and fingerprints it with SHA-256" do
      assert {:ok,
              %MovementRequest{
                type: unquote(type),
                amount: 100,
                currency: "DEMO",
                request_fingerprint: fingerprint
              }} = MovementRequest.validate(unquote(type), attrs(%{external_reference: "r-7"}))

      assert byte_size(fingerprint) == 32
    end

    test "[BE_6_9] rejects a #{type} amount that is not a positive integer" do
      for {amount, code} <- [{0, :not_positive}, {-5, :not_positive}, {1.5, :invalid_format}] do
        assert MovementRequest.validate(unquote(type), attrs(%{amount: amount})) ==
                 {:error, %{amount: code}}
      end
    end
  end

  test "[BE_6_9] gives the same request the same fingerprint, whatever the key or the id's case" do
    {:ok, first} = MovementRequest.validate(:earn, attrs())

    {:ok, retry} =
      MovementRequest.validate(
        :earn,
        attrs(%{idempotency_key: "other", wallet_id: String.upcase(@wallet_id)})
      )

    assert first.request_fingerprint == retry.request_fingerprint
  end

  test "[BE_6_9] gives a different fingerprint to another type or any other parameter" do
    {:ok, original} = MovementRequest.validate(:earn, attrs())
    {:ok, redeem} = MovementRequest.validate(:redeem, attrs())
    refute redeem.request_fingerprint == original.request_fingerprint

    for change <- [
          %{amount: 101},
          %{currency: "ACME"},
          %{wallet_id: "7a2e6d8b-9f1d-4b8c-8e4f-1b2c3d4e5f60"},
          %{external_reference: "receipt-7"}
        ] do
      {:ok, other} = MovementRequest.validate(:earn, attrs(change))
      refute other.request_fingerprint == original.request_fingerprint, inspect(change)
    end
  end

  for type <- [:earn, :redeem] do
    test "[BE_6_16] caps a #{type} amount at the business limit" do
      limit = MovementRequest.max_amount()

      assert {:ok, %MovementRequest{amount: ^limit}} =
               MovementRequest.validate(unquote(type), attrs(%{amount: limit}))

      for amount <- [limit + 1, 2 ** 63] do
        assert MovementRequest.validate(unquote(type), attrs(%{amount: amount})) ==
                 {:error, %{amount: :too_large}}
      end
    end
  end

  test "[BE_6_17] counts the external reference in code points, as the database does" do
    assert {:ok, _request} =
             MovementRequest.validate(
               :earn,
               attrs(%{external_reference: String.duplicate("r", 255)})
             )

    assert MovementRequest.validate(
             :earn,
             attrs(%{external_reference: String.duplicate("e\u0301", 128)})
           ) ==
             {:error, %{external_reference: :too_long}}
  end

  test "[BE_6_17] rejects NUL characters in the text fields" do
    assert MovementRequest.validate(
             :earn,
             attrs(%{external_reference: <<0>>, currency: "DE\0MO"})
           ) ==
             {:error, %{external_reference: :invalid_format, currency: :invalid_format}}
  end
end
