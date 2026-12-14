defmodule LoyaltyEngine.Members.UseCases.EnrolMember do
  @moduledoc """
  Use case that enrols a partner's customer (D46). It validates the data with
  `Enrolment.enrolment_changeset/2` and, in one transaction, links the global
  member with the customer's email, opens the wallet of a new member through
  the `Ledger` facade, stores the enrolment, and records the actor's
  `member_enrolled` in the audit log (D57); the whole use case, its checks
  too, runs as the audited change. After the commit of the outermost
  transaction it tells the customer, unless `notify: false`; a failed notice
  is only logged.
  """

  require Logger

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.PublicId
  alias LoyaltyEngine.Infrastructure.Transaction
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Members.Enrolment
  alias LoyaltyEngine.Members.Ports.EnrolmentNotifier
  alias LoyaltyEngine.Members.Ports.MemberEnroller
  alias LoyaltyEngine.Partners

  @typedoc "Why an enrolment fails."
  @type error ::
          {:invalid, Enrolment.errors()}
          | MemberEnroller.error()
          | :partner_not_found
          | :wallet_exists

  @typedoc "Options of an enrolment."
  @type opts :: [notify: boolean()]

  @doc """
  Enrols the customer through the `member_enroller` configured for
  `LoyaltyEngine.Members`, and notifies them through its
  `enrolment_notifier`. Returns the enrolment with its member.
  """
  @spec call(term(), term(), Actor.t(), opts()) :: {:ok, Enrolment.t()} | {:error, error()}
  def call(partner_id, attrs, actor, opts \\ []) do
    notify? = Keyword.get(opts, :notify, true)

    Audit.record_with(
      :member_enrolled,
      actor,
      fn -> enrol(partner_id, attrs, notify?) end,
      &entry/1
    )
  end

  defp enrol(partner_id, attrs, notify?) do
    with {:ok, partner} <- fetch_partner(partner_id),
         {:ok, changeset} <- enrolment_changeset(partner, attrs),
         {:ok, enrolment} <- link_and_enrol(changeset) do
      {:ok, notify_after_commit(enrolment, partner.name, notify?)}
    end
  end

  defp fetch_partner(partner_id) do
    with {:ok, uuid} <- PublicId.cast(partner_id),
         {:ok, partner} <- Partners.fetch_partner(uuid) do
      {:ok, partner}
    else
      {:error, :not_found} -> {:error, :partner_not_found}
    end
  end

  defp enrolment_changeset(partner, attrs) do
    changeset = Enrolment.enrolment_changeset(partner.public_id, attrs)

    if changeset.valid?,
      do: {:ok, changeset},
      else: {:error, {:invalid, Enrolment.error_codes(changeset)}}
  end

  # The audit entry: the partner, the member enrolled, and the customer (D58).
  defp entry(%Enrolment{member: member} = enrolment) do
    details = %{
      member: %{id: member.public_id, email: member.email},
      customer_reference: enrolment.customer_reference
    }

    {enrolment.partner_id, {:member, member.public_id}, details}
  end

  defp link_and_enrol(changeset) do
    email = Ecto.Changeset.fetch_field!(changeset, :email)

    with {:ok, member, link} <- member_enroller().link_member(email),
         :ok <- open_wallet(member, link) do
      member_enroller().enrol(changeset, member)
    end
  end

  defp open_wallet(member, :created) do
    with {:ok, _wallet} <- Ledger.open_wallet(member.public_id), do: :ok
  end

  defp open_wallet(_member, :existing), do: :ok

  defp notify_after_commit(enrolment, partner_name, true) do
    :ok = Transaction.after_commit(fn -> notify(enrolment, partner_name) end)
    enrolment
  end

  defp notify_after_commit(enrolment, _partner_name, false), do: enrolment

  defp notify(enrolment, partner_name) do
    case enrolment_notifier().notify(enrolment, partner_name) do
      :ok -> :ok
      {:error, reason} -> Logger.error("could not send an enrolment notice: #{inspect(reason)}")
    end
  end

  @spec member_enroller() :: MemberEnroller.t()
  defp member_enroller, do: Config.fetch!(LoyaltyEngine.Members, :member_enroller)

  @spec enrolment_notifier() :: EnrolmentNotifier.t()
  defp enrolment_notifier, do: Config.fetch!(LoyaltyEngine.Members, :enrolment_notifier)
end
