defmodule LoyaltyEngine.Ledger.MovementsTest do
  # Each movement runs with its notification in one database transaction
  # (D62), so these facade tests with Mox run inside the Ecto sandbox.
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  # A partner's public id; the doubles check that each operation passes it on.
  @partner "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"
  @member "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a"
  @actor {:user, "11111111-2222-4333-8444-555555555555", "op@example.com"}

  import Mox

  alias LoyaltyEngine.Audit.Entry, as: AuditEntry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Account
  alias LoyaltyEngine.Ledger.Entry
  alias LoyaltyEngine.Ledger.MemberLookupMock
  alias LoyaltyEngine.Ledger.MovementNotifierMock
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.PointsMoverMock
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.Wallet

  setup :verify_on_exit!

  setup do
    stub(EntryRecorderMock, :insert_entry, fn _entry -> :ok end)
    stub(MemberLookupMock, :fetch_member_email, fn @member -> {:ok, "ada@example.com"} end)
    :ok
  end

  # A transaction as the store returns it: the member account's entry, of the
  # signed amount, and the system account's, which balances it.
  defp movement(type, amount, reverses \\ nil) do
    program = %Program{currency: "DEMO", name: "Demo points"}
    member_account = %Account{program: program, wallet: %Wallet{member_id: @member}}

    %Transaction{
      public_id: Ecto.UUID.generate(),
      type: type,
      reverses: reverses,
      entries: [
        %Entry{amount: -amount, account: %Account{program: program, wallet: nil}},
        %Entry{amount: amount, account: member_account}
      ]
    }
  end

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
      assert Ledger.earn_points(@partner, %{attrs | amount: 0}, @actor) ==
               {:error, {:invalid, %{amount: :not_positive}}}
    end

    test "[BE_6_8] returns wallet not found for a wallet id that is not a UUID, without a lookup",
         %{attrs: attrs} do
      assert Ledger.earn_points(@partner, %{attrs | wallet_id: "42"}, @actor) ==
               {:error, :wallet_not_found}
    end

    test "[BE_8_2] passes on the store's errors, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :earn, fn @partner, _request ->
        {:error, :idempotency_key_reused}
      end)

      assert Ledger.earn_points(@partner, attrs, @actor) == {:error, :idempotency_key_reused}
    end

    test "[BE_8_2] earns through the configured store with the validated request, and notifies it in the same transaction",
         %{attrs: attrs} do
      transaction = movement(:earn, 100)

      expect(PointsMoverMock, :earn, fn @partner, %MovementRequest{} = request ->
        assert request.wallet_id == "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"
        assert request.amount == 100
        assert byte_size(request.request_fingerprint) == 32
        {:ok, transaction}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^transaction ->
        assert Repo.in_transaction?()
        :ok
      end)

      assert Ledger.earn_points(@partner, attrs, @actor) == {:ok, transaction}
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
      assert Ledger.redeem_points(@partner, %{attrs | amount: -1}, @actor) ==
               {:error, {:invalid, %{amount: :not_positive}}}

      assert Ledger.redeem_points(@partner, %{attrs | wallet_id: "42"}, @actor) ==
               {:error, :wallet_not_found}
    end

    test "[BE_8_2] passes on an insufficient balance, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :redeem, fn @partner, _request ->
        {:error, :insufficient_balance}
      end)

      assert Ledger.redeem_points(@partner, attrs, @actor) == {:error, :insufficient_balance}
    end

    test "[BE_8_2] redeems through the configured store with the validated request, and notifies it",
         %{attrs: attrs} do
      transaction = movement(:redeem, -30)

      expect(PointsMoverMock, :redeem, fn @partner, %MovementRequest{type: :redeem, amount: 30} ->
        {:ok, transaction}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^transaction -> :ok end)

      assert Ledger.redeem_points(@partner, attrs, @actor) == {:ok, transaction}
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
      assert Ledger.reverse_transaction(@partner, %{attrs | reason: nil}, @actor) ==
               {:error, {:invalid, %{reason: :required}}}

      assert Ledger.reverse_transaction(@partner, %{attrs | transaction_id: "42"}, @actor) ==
               {:error, :transaction_not_found}
    end

    test "[BE_8_2] passes on the store's errors, notifying nothing", %{attrs: attrs} do
      expect(PointsMoverMock, :reverse, fn @partner, _request ->
        {:error, :already_reversed}
      end)

      assert Ledger.reverse_transaction(@partner, attrs, @actor) == {:error, :already_reversed}
    end

    test "[BE_8_2] reverses through the configured store with the validated request, and notifies it",
         %{attrs: attrs} do
      reversal = movement(:reversal, -100, %Transaction{public_id: Ecto.UUID.generate()})

      expect(PointsMoverMock, :reverse, fn @partner, %ReversalRequest{reason: "refund"} ->
        {:ok, reversal}
      end)

      expect(MovementNotifierMock, :notify, fn @partner, ^reversal -> :ok end)

      assert Ledger.reverse_transaction(@partner, attrs, @actor) == {:ok, reversal}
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
                                        } ->
        {:ok, movement(:earn, 30)}
      end)

      expect(PointsMoverMock, :redeem, fn @partner, %MovementRequest{acted_by_api_key_id: @key} ->
        {:ok, movement(:earn, 30)}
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
        {:ok, movement(:earn, 30)}
      end)

      assert {:ok, _reversal} =
               Ledger.reverse_transaction(@partner, attrs, {:api_key, @key, "Till"})
    end
  end

  test "[BE_10_4] moves points without notifying them when asked not to" do
    transaction = movement(:earn, 100)
    expect(PointsMoverMock, :earn, fn @partner, _request -> {:ok, transaction} end)
    expect(PointsMoverMock, :redeem, fn @partner, _request -> {:ok, transaction} end)

    attrs = %{
      wallet_id: Ecto.UUID.generate(),
      currency: "DEMO",
      amount: 100,
      idempotency_key: "order-42"
    }

    assert Ledger.earn_points(@partner, attrs, @actor, notify: false) == {:ok, transaction}
    assert Ledger.redeem_points(@partner, attrs, @actor, notify: false) == {:ok, transaction}
  end

  describe "the audit log" do
    @attrs %{
      wallet_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
      currency: "DEMO",
      amount: 30,
      idempotency_key: "order-1"
    }

    setup do
      stub(MovementNotifierMock, :notify, fn @partner, _transaction -> :ok end)
      :ok
    end

    test "[BE_11_28] records the actor's earn and redemption, with the member account's movement" do
      earn = movement(:earn, 30)
      redemption = movement(:redeem, -30)
      expect(PointsMoverMock, :earn, fn @partner, _request -> {:ok, earn} end)
      expect(PointsMoverMock, :redeem, fn @partner, _request -> {:ok, redemption} end)

      for {action, transaction, amount} <- [
            {:points_earned, earn, 30},
            {:points_redeemed, redemption, -30}
          ] do
        expect(EntryRecorderMock, :insert_entry, fn %AuditEntry{} = entry ->
          assert %AuditEntry{
                   action: ^action,
                   actor_type: :user,
                   actor_id: "11111111-2222-4333-8444-555555555555",
                   actor_label: "op@example.com",
                   partner_id: @partner,
                   subject_type: :transaction,
                   details: %{
                     member: %{id: @member, email: "ada@example.com"},
                     amount: ^amount,
                     currency: "DEMO",
                     program: "Demo points"
                   }
                 } = entry

          assert entry.subject_id == transaction.public_id
          refute Map.has_key?(entry.details, :reversed_transaction_id)
          :ok
        end)
      end

      assert Ledger.earn_points(@partner, @attrs, @actor) == {:ok, earn}
      assert Ledger.redeem_points(@partner, @attrs, @actor) == {:ok, redemption}
    end

    test "[BE_11_28] records a reversal with the transaction it reverses" do
      original = %Transaction{public_id: Ecto.UUID.generate()}
      reversal = movement(:reversal, -30, original)
      expect(PointsMoverMock, :reverse, fn @partner, _request -> {:ok, reversal} end)

      expect(EntryRecorderMock, :insert_entry, fn %AuditEntry{} = entry ->
        assert entry.action == :transaction_reversed
        assert entry.subject_id == reversal.public_id
        assert entry.details.amount == -30
        assert entry.details.reversed_transaction_id == original.public_id
        :ok
      end)

      attrs = %{transaction_id: original.public_id, reason: "refund", idempotency_key: "undo-1"}
      assert Ledger.reverse_transaction(@partner, attrs, @actor) == {:ok, reversal}
    end

    test "[BE_11_28] records no movement that is rejected or invalid" do
      expect(PointsMoverMock, :redeem, fn @partner, _request ->
        {:error, :insufficient_balance}
      end)

      expect(EntryRecorderMock, :insert_entry, 0, fn _entry -> :ok end)

      assert Ledger.redeem_points(@partner, @attrs, @actor) == {:error, :insufficient_balance}

      assert {:error, {:invalid, _errors}} =
               Ledger.earn_points(@partner, %{@attrs | amount: 0}, @actor)
    end

    test "[BE_11_28] rolls the movement back when its entry cannot be recorded" do
      expect(PointsMoverMock, :earn, fn @partner, _request -> {:ok, movement(:earn, 30)} end)
      expect(EntryRecorderMock, :insert_entry, fn _entry -> raise "the log is unavailable" end)

      assert_raise RuntimeError, "the log is unavailable", fn ->
        Ledger.earn_points(@partner, @attrs, @actor)
      end

      refute Repo.in_transaction?()
    end
  end
end
