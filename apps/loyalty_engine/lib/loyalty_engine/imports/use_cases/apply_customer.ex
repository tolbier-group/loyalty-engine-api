defmodule LoyaltyEngine.Imports.UseCases.ApplyCustomer do
  @moduledoc """
  Use case that applies a customer of an import through the `Members` facade
  (D68): it enrols an unknown one, without a notice, and changes only the name
  of a known one, as the import's actor. Applying it again changes nothing.
  """

  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Outcome
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Enrolment

  # The fields of an enrolment, in the order their errors are reported.
  @fields [:customer_reference, :name, :email]

  @doc "Applies the row's customer. Raises on an error that is not the customer's."
  @spec call(Row.t()) :: Outcome.t()
  def call(%Row{record: :customer, import: %Import{partner_id: partner_id} = import} = row) do
    actor = Import.actor(import)

    attrs = %{
      customer_reference: row.customer_reference,
      name: given(row.data["name"]),
      email: given(row.data["email"])
    }

    case Members.fetch_member_by_reference(partner_id, row.customer_reference) do
      {:ok, enrolment} -> update(enrolment, attrs, actor)
      {:error, :not_found} -> enrol(partner_id, attrs, actor)
    end
  end

  # A blank value counts as missing.
  defp given(nil), do: nil

  defp given(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp enrol(partner_id, attrs, actor),
    do: outcome(Members.enrol(partner_id, attrs, actor, notify: false))

  defp update(enrolment, %{name: name, email: email}, actor) do
    cond do
      not same_email?(enrolment, email) -> {:failed, "email_mismatch"}
      is_nil(name) -> :applied
      true -> outcome(Members.rename(enrolment, name, actor))
    end
  end

  defp same_email?(_enrolment, nil), do: true

  defp same_email?(%Enrolment{member: %{email: known}}, email),
    do: String.downcase(known) == String.downcase(email)

  defp outcome({:ok, %Enrolment{}}), do: :applied
  defp outcome({:error, {:invalid, errors}}), do: Outcome.invalid(errors, @fields)
  defp outcome({:error, :already_enrolled}), do: {:failed, "already_enrolled"}
end
