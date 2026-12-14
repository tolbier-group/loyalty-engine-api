defmodule LoyaltyEngine.Members.UseCases.RenameMember do
  @moduledoc """
  Use case that changes the name a partner gives its customer, with the rules
  of an enrolment's name (D68), and records the actor's `member_renamed` in
  the audit log in the same transaction (D57); the whole use case, its check
  too, runs as the audited change. The same name changes nothing and records
  nothing.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Members.Enrolment
  alias LoyaltyEngine.Members.Ports.MemberEnroller

  @doc """
  Renames the customer through the `member_enroller` configured for
  `LoyaltyEngine.Members`. The enrolment comes with its member.
  """
  @spec call(Enrolment.t(), term(), Actor.t()) ::
          {:ok, Enrolment.t()} | {:error, {:invalid, Enrolment.errors()}}
  def call(%Enrolment{} = enrolment, name, actor) do
    Audit.record_with(
      :member_renamed,
      actor,
      fn -> rename(enrolment, name) end,
      &entry(&1, enrolment.name)
    )
  end

  defp rename(enrolment, name) do
    changeset = Enrolment.name_changeset(enrolment, name)

    cond do
      not changeset.valid? -> {:error, {:invalid, Enrolment.error_codes(changeset)}}
      changeset.changes == %{} -> {:ok, enrolment}
      true -> member_enroller().rename(changeset)
    end
  end

  # The audit entry: the partner, the member, and both names (D58). A member is
  # renamed again and again, so each renaming is recorded; the same name is
  # no change.
  defp entry(%Enrolment{name: name}, name), do: :unchanged

  defp entry(%Enrolment{member: member} = enrolment, previous_name) do
    details = %{
      member: %{id: member.public_id, email: member.email},
      customer_reference: enrolment.customer_reference,
      previous_name: previous_name,
      name: enrolment.name
    }

    {enrolment.partner_id, {:member, :each_time}, details}
  end

  @spec member_enroller() :: MemberEnroller.t()
  defp member_enroller, do: Config.fetch!(LoyaltyEngine.Members, :member_enroller)
end
