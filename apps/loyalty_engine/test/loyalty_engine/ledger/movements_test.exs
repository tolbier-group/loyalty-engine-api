defmodule LoyaltyEngine.Ledger.MovementsTest do
  # Each movement runs with its notification in one database transaction
  # (D62), so these facade tests with Mox run inside the Ecto sandbox.
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  # A partner's public id; the doubles check that each operation passes it on.
  @partner "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"

  import Mox

  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.MovementNotifierMock
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.PointsMoverMock
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction

  setup :verify_on_exit!

  describe "earn_points/1" do
    setup do
      %{
        attrs: %{
          wallet_id: "0B9E2D4C-1A2B-4C3D-8E9F-A0B1C2D3E4F5",
          currency: "DEMO",
          amount: 100,
          idempotency_key: "order-42"
        }
      }
    end

    test "[BE_6_8] rejects an invalid request without reaching the store", %{attrs: attrs} do
      assert Ledger.earn_points(@partner, %{attrs | amount: 0}) ==
               {:error, {:invalid, %{amount: :not_positive}}}
    end

    test "[BE_6_8] returns wallet not found for a wallet id that is not a UUID, without a lookup",
         %{attrs: attrs} do
      assert Ledger.earn_points(@partner, %{attrs | wallet_id: "42"}) ==
               {:error, :wallet_not_found}
    end

    test "[BE_8_2] passes on the store's errors, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :earn, fn @partner, _request, _opts ->
        {:error, :idempotency_key_reused}
      end)

      assert Ledger.earn_points(@partner, attrs) == {:error, :idempotency_key_reused}
    end

    test "[BE_8_2] earns through the configured store with the validated request, and notifies it in the same transaction",
         %{attrs: attrs} do
      transaction = %Transaction{type: :earn}

      expect(PointsMoverMock, :earn, fn @partner, %MovementRequest{} = request, _opts ->
        assert request.wallet_id == "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"
        assert request.amount == 100
        assert byte_size(request.request_fingerprint) == 32
        {:ok, transaction}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^transaction ->
        assert Repo.in_transaction?()
        :ok
      end)

      assert Ledger.earn_points(@partner, attrs) == {:ok, transaction}
    end
  end

  describe "redeem_points/1" do
    setup do
      %{
        attrs: %{
          wallet_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
          currency: "DEMO",
          amount: 30,
          idempotency_key: "discount-7"
        }
      }
    end

    test "[BE_6_9] rejects an invalid request or a wallet id that is not a UUID, without the store",
         %{attrs: attrs} do
      assert Ledger.redeem_points(@partner, %{attrs | amount: -1}) ==
               {:error, {:invalid, %{amount: :not_positive}}}

      assert Ledger.redeem_points(@partner, %{attrs | wallet_id: "42"}) ==
               {:error, :wallet_not_found}
    end

    test "[BE_8_2] passes on an insufficient balance, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :redeem, fn @partner, _request, _opts ->
        {:error, :insufficient_balance}
      end)

      assert Ledger.redeem_points(@partner, attrs) == {:error, :insufficient_balance}
    end

    test "[BE_8_2] redeems through the configured store with the validated request, and notifies it",
         %{attrs: attrs} do
      transaction = %Transaction{type: :redeem}

      expect(PointsMoverMock, :redeem, fn @partner,
                                          %MovementRequest{type: :redeem, amount: 30},
                                          _opts ->
        {:ok, transaction}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^transaction -> :ok end)

      assert Ledger.redeem_points(@partner, attrs) == {:ok, transaction}
    end
  end

  describe "reverse_transaction/1" do
    setup do
      %{
        attrs: %{
          transaction_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
          reason: "refund",
          idempotency_key: "undo-42"
        }
      }
    end

    test "[BE_6_10] rejects an invalid request or a transaction id that is not a UUID",
         %{attrs: attrs} do
      assert Ledger.reverse_transaction(@partner, %{attrs | reason: nil}) ==
               {:error, {:invalid, %{reason: :required}}}

      assert Ledger.reverse_transaction(@partner, %{attrs | transaction_id: "42"}) ==
               {:error, :transaction_not_found}
    end

    test "[BE_8_2] passes on the store's errors, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :reverse, fn @partner, _request ->
        {:error, :already_reversed}
      end)

      assert Ledger.reverse_transaction(@partner, attrs) == {:error, :already_reversed}
    end

    test "[BE_8_2] reverses through the configured store with the validated request, and notifies it",
         %{attrs: attrs} do
      reversal = %Transaction{type: :reversal}

      expect(PointsMoverMock, :reverse, fn @partner, %ReversalRequest{reason: "refund"} ->
        {:ok, reversal}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^reversal -> :ok end)

      assert Ledger.reverse_transaction(@partner, attrs) == {:ok, reversal}
    end
  end

  describe "the actor" do
    @user "11111111-2222-4333-8444-555555555555"
    @key "66666666-7777-4888-8999-aaaaaaaaaaaa"

    setup do
      stub(MovementNotifierMock, :notify, fn @partner, _transaction -> :ok end)
      :ok
    end

    test "[BE_7_17] an earn and a redemption record the user who moved the points" do
      attrs = %{
        wallet_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
        currency: "ACME",
        amount: 30,
        idempotency_key: "order-1"
      }

      expect(PointsMoverMock, :earn, fn @partner,
                                        %MovementRequest{
                                          acted_by_user_id: @user,
                                          acted_by_api_key_id: nil
                                        },
                                        _opts ->
        {:ok, %Transaction{}}
      end)

      expect(PointsMoverMock, :redeem, fn @partner,
                                          %MovementRequest{acted_by_api_key_id: @key},
                                          _opts ->
        {:ok, %Transaction{}}
      end)

      assert {:ok, _earn} = Ledger.earn_points(@partner, attrs, {:user, @user, "ada@example.com"})
      assert {:ok, _redeem} = Ledger.redeem_points(@partner, attrs, {:api_key, @key, "Till"})
    end

    test "[BE_7_17] a reversal records the API key that reversed it" do
      attrs = %{
        transaction_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
        reason: "refund",
        idempotency_key: "undo-1"
      }

      expect(PointsMoverMock, :reverse, fn @partner,
                                           %ReversalRequest{
                                             acted_by_user_id: nil,
                                             acted_by_api_key_id: @key
                                           } ->
        {:ok, %Transaction{}}
      end)

      assert {:ok, _reversal} =
               Ledger.reverse_transaction(@partner, attrs, {:api_key, @key, "Till"})
    end
  end

  test "[BE_10_4] moves points without notifying them when asked not to" do
    transaction = %Transaction{type: :earn}
    expect(PointsMoverMock, :earn, fn @partner, _request, _opts -> {:ok, transaction} end)
    expect(PointsMoverMock, :redeem, fn @partner, _request, _opts -> {:ok, transaction} end)

    attrs = %{
      wallet_id: Ecto.UUID.generate(),
      currency: "DEMO",
      amount: 100,
      idempotency_key: "order-42"
    }

    assert Ledger.earn_points(@partner, attrs, nil, notify: false) == {:ok, transaction}
    assert Ledger.redeem_points(@partner, attrs, nil, notify: false) == {:ok, transaction}
  end

  test "[BE_10_16] asks the store not to load the transaction back when told so" do
    transaction = %Transaction{type: :earn}
    expect(PointsMoverMock, :earn, fn @partner, _request, [load: false] -> {:ok, transaction} end)

    expect(PointsMoverMock, :redeem, fn @partner, _request, [load: false] ->
      {:ok, transaction}
    end)

    attrs = %{
      wallet_id: Ecto.UUID.generate(),
      currency: "DEMO",
      amount: 100,
      idempotency_key: "order-42"
    }

    opts = [notify: false, load: false]
    assert Ledger.earn_points(@partner, attrs, nil, opts) == {:ok, transaction}
    assert Ledger.redeem_points(@partner, attrs, nil, opts) == {:ok, transaction}
  end
end
