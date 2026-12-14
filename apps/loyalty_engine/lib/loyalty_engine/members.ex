defmodule LoyaltyEngine.Members do
  @moduledoc """
  Public facade of the members context, which owns the global members and the
  partners' enrolments of them (D46). Every operation of a partner acts for
  it, which sees its members only through its enrolments; the operator's
  views read every member with all their enrolments (D49). Enrolling a new
  member also opens their wallet in the `Ledger` context. Each function that
  changes state takes its actor and records the change in the audit log
  (D57).
  """

  # Members opens wallets through the Ledger facade, reads the partner's name
  # from Partners, and records its changes in Audit; none calls back.
  use Boundary,
    deps: [
      LoyaltyEngine.Audit,
      LoyaltyEngine.Infrastructure,
      LoyaltyEngine.Ledger,
      LoyaltyEngine.Partners
    ],
    exports: [Member, Enrolment]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Members.Enrolment
  alias LoyaltyEngine.Members.Member
  alias LoyaltyEngine.Members.UseCases.BrowseMembers
  alias LoyaltyEngine.Members.UseCases.EnrolMember
  alias LoyaltyEngine.Members.UseCases.FetchMember
  alias LoyaltyEngine.Members.UseCases.FindMemberByEmail
  alias LoyaltyEngine.Members.UseCases.ListMembers
  alias LoyaltyEngine.Members.UseCases.RenameMember

  @typedoc "The public id of the partner an operation acts for."
  @type partner_id :: Ecto.UUID.t()

  @doc """
  Enrols a partner's customer, linked to the global member with the same
  email, which is created with their wallet when there is none, and records
  the actor's `member_enrolled`. The customer gets a notice by email unless
  `notify: false`.

  Returns the enrolment with its member, `{:error, {:invalid, errors}}` with
  one error code per invalid field, `{:error, :customer_reference_taken}`,
  `{:error, :already_enrolled}` when the partner already enrolled the member,
  `{:error, :partner_not_found}`, or `{:error, :wallet_exists}` when the
  wallet of a new member already exists.
  """
  @spec enrol(partner_id(), term(), Actor.t(), EnrolMember.opts()) ::
          {:ok, Enrolment.t()} | {:error, EnrolMember.error()}
  defdelegate enrol(partner_id, attrs, actor, opts \\ []), to: EnrolMember, as: :call

  @doc """
  Lists the partner's enrolments one page at a time, in a stable order by
  enrolment. The page has optional `:number` and `:size` values (D18);
  invalid ones return `{:error, :invalid_page}`.
  """
  @spec list_members(partner_id(), term()) ::
          {:ok, ListMembers.listing()} | {:error, :invalid_page}
  defdelegate list_members(partner_id, page_attrs), to: ListMembers, as: :call

  @doc """
  Fetches the partner's enrolment of the member with the public id, or
  returns `{:error, :not_found}` when the partner did not enrol them.
  """
  @spec fetch_member(partner_id(), term()) :: {:ok, Enrolment.t()} | {:error, :not_found}
  defdelegate fetch_member(partner_id, member_id), to: FetchMember, as: :call

  @doc """
  Fetches the partner's enrolment with the customer reference, or returns
  `{:error, :not_found}` when the partner has no such customer.
  """
  @spec fetch_member_by_reference(partner_id(), term()) ::
          {:ok, Enrolment.t()} | {:error, :not_found}
  defdelegate fetch_member_by_reference(partner_id, customer_reference),
    to: FetchMember,
    as: :by_reference

  @doc """
  Changes the name the partner gives its customer, an enrolment with its
  member, and records the actor's `member_renamed`, or returns
  `{:error, {:invalid, errors}}` with the error code of the name. The same
  name changes and records nothing.
  """
  @spec rename(Enrolment.t(), term(), Actor.t()) ::
          {:ok, Enrolment.t()} | {:error, {:invalid, Enrolment.errors()}}
  defdelegate rename(enrolment, name, actor), to: RenameMember, as: :call

  @doc """
  Lists the partner's enrolments of the members with the public ids, in the
  order of enrolment, leaving out the members it did not enrol (D50).
  """
  @spec list_members_by_ids(partner_id(), [term()]) :: [Enrolment.t()]
  defdelegate list_members_by_ids(partner_id, member_ids), to: FetchMember, as: :many

  @doc """
  Lists every member one page at a time, across partners, each with all their
  enrolments, for the operator (D49). The page has optional `:number` and
  `:size` values (D18); invalid ones return `{:error, :invalid_page}`. The
  filter's optional `:email` keeps the members whose email contains it, in any
  case (D54), and its optional `:partner_id` those the partner of that public
  id enrolled; one that is not a UUID keeps none.
  """
  @spec list_all_members(term(), BrowseMembers.filter()) ::
          {:ok, BrowseMembers.listing()} | {:error, :invalid_page}
  def list_all_members(page_attrs, filter \\ %{}), do: BrowseMembers.list(page_attrs, filter)

  @doc "Fetches any member with all their enrolments, for the operator (D49)."
  @spec fetch_any_member(term()) :: {:ok, Member.t()} | {:error, :not_found}
  defdelegate fetch_any_member(member_id), to: BrowseMembers, as: :fetch

  @doc "The number of members each given partner enrolled, `0` for none."
  @spec count_enrolments_by_partners([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => non_neg_integer()}
  defdelegate count_enrolments_by_partners(partner_ids), to: BrowseMembers, as: :count_by_partners

  @doc """
  The member with the email, without regard to case and without their
  enrolments, so the member can sign in (D67).
  """
  @spec fetch_member_by_email(String.t()) :: {:ok, Member.t()} | {:error, :not_found}
  defdelegate fetch_member_by_email(email), to: FindMemberByEmail, as: :call

  @doc "The number of members of the platform, each counted once, for the operator (D53)."
  @spec count_members() :: non_neg_integer()
  defdelegate count_members, to: BrowseMembers, as: :count
end
