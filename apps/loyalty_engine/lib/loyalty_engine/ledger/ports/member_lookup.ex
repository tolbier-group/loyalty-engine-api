defmodule LoyaltyEngine.Ledger.Ports.MemberLookup do
  @moduledoc """
  Outbound port that finds the email of a wallet's member, so a movement's
  audit entry names the member as they were then (D57, D58). A bridge
  implements it with the `Members` facade, which depends on `Ledger`.
  """

  @typedoc "A module that implements this port."
  @type t :: module()

  @doc "The email of the member with the public id."
  @callback fetch_member_email(Ecto.UUID.t()) :: {:ok, String.t()} | {:error, :not_found}
end
