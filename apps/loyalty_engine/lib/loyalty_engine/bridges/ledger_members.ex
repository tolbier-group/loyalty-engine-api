defmodule LoyaltyEngine.Bridges.LedgerMembers do
  @moduledoc """
  Implements the ledger's `MemberLookup` port with the members' facade
  (D57), so a movement's audit entry names its member without `Ledger`
  depending on `Members`, which depends on it.
  """

  @behaviour LoyaltyEngine.Ledger.Ports.MemberLookup

  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Member

  @impl true
  @spec fetch_member_email(Ecto.UUID.t()) :: {:ok, String.t()} | {:error, :not_found}
  def fetch_member_email(member_id) do
    with {:ok, %Member{email: email}} <- Members.fetch_any_member(member_id), do: {:ok, email}
  end
end
