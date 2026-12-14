defmodule LoyaltyEngine.Partners.UseCases.OnboardPartner do
  @moduledoc """
  Use case that onboards a partner (D51): in one transaction it registers the
  partner, creates its first program in `Ledger`, and, given an email,
  registers its first partner user in `Identity`; after the commit of the
  outermost transaction it invites that user by email unless `invite: false`
  (D57). Nothing is created when a part
  is rejected. Each part is validated in that order, so the errors are those
  of the first rejected part, named by the field of the onboarding. It
  records the actor's `partner_onboarded` in the audit log in the same
  transaction, for the new partner, with its name and its program's name
  and currency (D57, D58); the whole use case runs as the audited change.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Infrastructure.Transaction
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Partners.Partner
  alias LoyaltyEngine.Partners.UseCases.RegisterPartner

  @typedoc "A field of the onboarding."
  @type field :: :name | :program_name | :currency | :user_email

  @typedoc "Why the onboarding was rejected."
  @type error ::
          {:invalid, %{optional(field()) => atom()}}
          | :name_taken
          | :currency_taken
          | :email_taken

  @typedoc "Whether to email the first user their invitation; `true` by default."
  @type opts :: [invite: boolean()]

  @typedoc "What the onboarding created; `user` is `nil` without a user email."
  @type onboarded :: %{partner: Partner.t(), program: Program.t(), user: User.t() | nil}

  @doc """
  Onboards a partner from its `:name`, its first program's `:currency` and
  optional `:program_name`, the partner's name by default, and an optional
  `:user_email`.
  """
  @spec call(map(), Actor.t(), opts()) :: {:ok, onboarded()} | {:error, error()}
  def call(attrs, actor, opts \\ []) when is_map(attrs) do
    invite? = Keyword.get(opts, :invite, true)
    Audit.record_with(:partner_onboarded, actor, fn -> onboard(attrs, invite?) end, &entry/1)
  end

  # The audit entry: the new partner, as both the partner and the subject,
  # with its name and its program's (D58).
  defp entry(%{partner: partner, program: program}) do
    details = %{partner: partner.name, program: program.name, currency: program.currency}
    {partner.public_id, {:partner, partner.public_id}, details}
  end

  defp onboard(attrs, invite?) do
    with {:ok, partner} <- register_partner(attrs),
         {:ok, program} <- create_program(partner, attrs),
         {:ok, user} <- register_user(partner, attrs[:user_email]) do
      if invite?, do: invite_after_commit(user, partner)
      {:ok, %{partner: partner, program: program, user: user}}
    end
  end

  defp invite_after_commit(nil, _partner), do: :ok

  defp invite_after_commit(user, partner),
    do: Transaction.after_commit(fn -> :ok = Identity.invite_user(user, partner.name) end)

  defp register_partner(attrs) do
    with {:error, {:invalid, errors}} <- RegisterPartner.call(%{name: attrs[:name]}),
         do: {:error, {:invalid, Map.take(errors, [:name])}}
  end

  defp create_program(partner, attrs) do
    program = %{name: attrs[:program_name] || partner.name, currency: attrs[:currency]}

    case Ledger.create_program(partner.public_id, program) do
      {:error, {:invalid, errors}} -> {:error, {:invalid, rename(errors, name: :program_name)}}
      other -> other
    end
  end

  defp register_user(_partner, nil), do: {:ok, nil}

  defp register_user(partner, email) do
    case Identity.register_user(%{email: email, partner_id: partner.public_id}) do
      {:error, {:invalid, errors}} ->
        {:error, {:invalid, errors |> Map.take([:email]) |> rename(email: :user_email)}}

      other ->
        other
    end
  end

  defp rename(errors, names),
    do: Map.new(errors, fn {field, code} -> {Keyword.get(names, field, field), code} end)
end
