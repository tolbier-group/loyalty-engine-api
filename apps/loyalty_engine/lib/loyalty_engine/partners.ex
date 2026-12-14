defmodule LoyaltyEngine.Partners do
  @moduledoc """
  Public facade of the partners context, which owns the partners: the
  companies whose programs live in `Ledger` and whose staff in `Identity`
  (D45). Other contexts refer to a partner by its public id. Onboarding a
  partner and inviting a user take their actor and record the change in the
  audit log (D57).
  """

  # Onboarding creates the first program in Ledger and the first user in
  # Identity (D51), and both record their changes in Audit; none calls back.
  use Boundary,
    deps: [
      LoyaltyEngine.Audit,
      LoyaltyEngine.Infrastructure,
      LoyaltyEngine.Identity,
      LoyaltyEngine.Ledger
    ],
    exports: [Partner, Ports.RegistrationNotifier]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Partners.Partner
  alias LoyaltyEngine.Partners.UseCases.FetchPartner
  alias LoyaltyEngine.Partners.UseCases.InviteUser
  alias LoyaltyEngine.Partners.UseCases.ListPartners
  alias LoyaltyEngine.Partners.UseCases.OnboardPartner
  alias LoyaltyEngine.Partners.UseCases.RegisterPartner

  # Created by the migration that adds partners; it owns the demo program.
  @demo_partner_id "00000000-0000-4000-8000-000000000001"

  @doc """
  Registers a partner. Returns `{:error, {:invalid, errors}}` with one error
  code per invalid field, or `{:error, :name_taken}`.
  """
  @spec register(term()) :: {:ok, Partner.t()} | {:error, RegisterPartner.error()}
  defdelegate register(attrs), to: RegisterPartner, as: :call

  @doc """
  Onboards a partner in one transaction (D51): the partner from `:name`, its
  first program from `:currency` and an optional `:program_name`, and, from
  an optional `:user_email`, its first partner user, who is invited by email
  after the commit unless `invite: false`, and records the actor's
  `partner_onboarded`. Nothing is created when a part is rejected:
  `{:error, {:invalid, errors}}` names the fields of the onboarding, or
  `:name_taken`, `:currency_taken`, or `:email_taken`.
  """
  @spec onboard(map(), Actor.t(), OnboardPartner.opts()) ::
          {:ok, OnboardPartner.onboarded()} | {:error, OnboardPartner.error()}
  defdelegate onboard(attrs, actor, opts \\ []), to: OnboardPartner, as: :call

  @doc """
  Invites a colleague with an `:email` to a partner on behalf of a user of the
  partner or an operator: registers them as a user of the partner, records
  the actor's `user_invited`, and, once committed, emails them an invitation
  (D59).
  """
  @spec invite_user(User.t(), term(), map(), Actor.t()) ::
          {:ok, User.t()} | {:error, InviteUser.error()}
  defdelegate invite_user(inviter, partner_id, attrs, actor), to: InviteUser, as: :call

  @doc "Fetches a partner by public id, or returns `{:error, :not_found}`."
  @spec fetch_partner(term()) :: {:ok, Partner.t()} | {:error, :not_found}
  defdelegate fetch_partner(public_id), to: FetchPartner, as: :call

  @doc """
  Lists every partner one page at a time, in the order of registration, for
  the operator (D49). The page has optional `:number` and `:size` values
  (D18); invalid ones return `{:error, :invalid_page}`.
  """
  @spec list_partners(term()) :: {:ok, ListPartners.listing()} | {:error, :invalid_page}
  defdelegate list_partners(page_attrs), to: ListPartners, as: :call

  @doc "The partners of the given public ids, by id; unknown ids are left out."
  @spec list_partners_by_ids([term()]) :: %{Ecto.UUID.t() => Partner.t()}
  defdelegate list_partners_by_ids(ids), to: ListPartners, as: :by_ids

  @doc "The number of partners of the platform, for the operator (D53)."
  @spec count_partners() :: non_neg_integer()
  defdelegate count_partners, to: ListPartners, as: :count

  @doc """
  The public id of the demo partner, which a migration creates with the demo
  program. It is an ordinary partner: no request acts for it unless it is
  the caller's partner or the one an operator names (D72).
  """
  @spec demo_partner_id() :: Ecto.UUID.t()
  def demo_partner_id, do: @demo_partner_id
end
