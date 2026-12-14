defmodule LoyaltyEngine.Release do
  @moduledoc """
  Tasks run from a release, where Mix is not available. The deployment runs
  `migrate/0` before starting the new version:

      bin/loyalty_engine_api eval "LoyaltyEngine.Release.migrate()"

  An operator creates the first user, who can then sign in (D42):

      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_user("ada@example.com", operator: true)'

  An operator creates a partner with its first program, and its users
  (D45):

      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_partner("Acme", currency: "ACME", user: "ada@acme.com")'
      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_user("ada@acme.com", partner: "<partner id>")'

  An operator makes an operator a permanent demo link, which signs in any
  number of times while `DEMO_LINKS_ENABLED` is true, and deletes it (D65).
  Making another replaces the operator's link:

      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_demo_link("demo@example.com")'
      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.delete_demo_link("demo@example.com")'

  A demo fills a partner's members list with fake customers and their
  wallets:

      bin/loyalty_engine_api eval 'LoyaltyEngine.Release.seed_members("<partner id>", 100)'
  """

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Partners

  @app :loyalty_engine

  @first_names ~w(Ada Grace Alan Barbara Edsger Margaret Donald Frances John Radia)
  @last_names ~w(Lovelace Hopper Turing Liskov Dijkstra Hamilton Knuth Allen Backus Perlman)

  # How many fake members a seed created, and how many already existed.
  @typep seed_result :: %{created: non_neg_integer(), existing: non_neg_integer()}

  @doc "Runs the pending migrations of the repository and returns their versions."
  @spec migrate() :: [non_neg_integer()]
  def migrate do
    Application.load(@app)
    {:ok, versions, _apps} = Ecto.Migrator.with_repo(Repo, &Ecto.Migrator.run(&1, :up, all: true))
    versions
  end

  @doc """
  Creates a user from a release, with the repository started only for it,
  and prints the result.
  """
  @spec create_user(String.t(), keyword()) :: :ok | {:error, String.t()}
  def create_user(email, opts \\ []) do
    Application.load(@app)

    {:ok, result, _apps} =
      Ecto.Migrator.with_repo(Repo, fn _repo -> register_user(email, opts) end)

    report(result)
  end

  @doc """
  Registers a user, as an operator with `operator: true` and as the staff of
  a partner with `partner: id`, and describes the result for a person. Used
  by `create_user/2` and the Mix task.
  """
  @spec register_user(String.t(), keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def register_user(email, opts) do
    attrs = %{
      email: email,
      operator: Keyword.get(opts, :operator, false),
      partner_id: Keyword.get(opts, :partner)
    }

    case Identity.register_user(attrs) do
      {:ok, user} ->
        roles = user |> Identity.roles() |> Enum.map_join(", ", &to_string/1)

        {:ok,
         "Created the user #{user.email} with roles: #{if roles == "", do: "none", else: roles}"}

      {:error, :email_taken} ->
        {:error, "The email is already used by another user"}

      {:error, :partner_not_found} ->
        {:error, "The partner does not exist"}

      {:error, {:invalid, errors}} ->
        {:error, "Invalid user: " <> describe_errors(errors)}
    end
  end

  @doc """
  Creates a partner and its first program from a release, with the
  repository started only for it, and prints the result.
  """
  @spec create_partner(String.t(), keyword()) :: :ok | {:error, String.t()}
  def create_partner(name, opts) do
    Application.load(@app)

    {:ok, result, _apps} =
      Ecto.Migrator.with_repo(Repo, fn _repo -> register_partner(name, opts) end)

    report(result)
  end

  @doc """
  Makes the operator of the email a permanent demo link from a release, and
  prints its URL, shown only now (D65).
  """
  @spec create_demo_link(String.t()) :: :ok | {:error, String.t()}
  def create_demo_link(email), do: with_repo(fn -> make_demo_link(email) end)

  @doc "Deletes the demo link of the user with the email from a release (D65)."
  @spec delete_demo_link(String.t()) :: :ok | {:error, String.t()}
  def delete_demo_link(email), do: with_repo(fn -> remove_demo_link(email) end)

  @doc "Makes a demo link and describes it for a person. Used by `create_demo_link/1`."
  @spec make_demo_link(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def make_demo_link(email) do
    case Identity.create_demo_link(email) do
      {:ok, %{user: user, url: url}} ->
        {:ok,
         "The demo link of the operator #{user.email}, shown only now, signs in " <>
           "while DEMO_LINKS_ENABLED is true:\n#{url}"}

      {:error, :email_taken} ->
        {:error, "The email is a partner user's"}

      {:error, {:invalid, errors}} ->
        {:error, "Invalid user: " <> describe_errors(errors)}
    end
  end

  @doc "Deletes a demo link and describes the result. Used by `delete_demo_link/1`."
  @spec remove_demo_link(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def remove_demo_link(email) do
    case Identity.delete_demo_link(email) do
      :ok -> {:ok, "Deleted the demo link of #{email}"}
      {:error, :not_found} -> {:error, "No demo link of #{email}"}
    end
  end

  defp with_repo(run) do
    Application.load(@app)
    {:ok, result, _apps} = Ecto.Migrator.with_repo(Repo, fn _repo -> run.() end)
    report(result)
  end

  defp describe_errors(errors),
    do: Enum.map_join(errors, ", ", fn {field, code} -> "#{field} #{code}" end)

  # Prints the result, an error to standard error, and returns an error so the
  # command's caller sees it too.
  defp report({:ok, message}), do: IO.puts(message)

  defp report({:error, message}) do
    IO.puts(:stderr, message)
    {:error, message}
  end

  @doc """
  Onboards a partner, its first program, and, with `:user`, its first partner
  user, together or none (D51), from the partner's name, the program's
  `:currency`, and an optional `:program` name, the partner's by default, and
  describes the result for a person. The user is not emailed: a release does
  not run the mailer, so they ask for a sign-in link. No one signs in to a
  release, so the audit log records the system actor `release` (D57). Used
  by `create_partner/2` and the Mix task.
  """
  @spec register_partner(String.t(), keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def register_partner(name, opts) do
    attrs = %{
      name: name,
      program_name: opts[:program],
      currency: opts[:currency],
      user_email: opts[:user]
    }

    case Partners.onboard(attrs, Actor.release(), invite: false) do
      {:ok, %{partner: partner, program: program, user: user}} ->
        {:ok,
         "Created the partner #{partner.name} (#{partner.public_id}) " <>
           "with the program #{program.name} in #{program.currency}" <> describe_user(user)}

      {:error, reason} ->
        {:error, describe_partner_error(reason)}
    end
  end

  defp describe_user(nil), do: ""
  defp describe_user(user), do: " and its user #{user.email}"

  defp describe_partner_error(:name_taken), do: "The name is already used by another partner"

  defp describe_partner_error(:currency_taken),
    do: "The currency is already used by another program"

  defp describe_partner_error(:email_taken), do: "The email is already used by another user"

  defp describe_partner_error({:invalid, errors}),
    do:
      "Invalid partner: " <>
        Enum.map_join(errors, ", ", fn {field, code} -> "#{field} #{code}" end)

  @doc """
  Registers fake members with their wallets for a partner from a release,
  with the repository started only for it, and prints the result.
  """
  @spec seed_members(String.t(), pos_integer()) :: :ok | {:error, String.t()}
  def seed_members(partner_id, count) do
    Application.load(@app)

    {:ok, result, _apps} =
      Ecto.Migrator.with_repo(Repo, fn _repo -> register_fake_members(partner_id, count) end)

    report(result)
  end

  @doc """
  Enrols `count` fake customers of the partner, numbered from 1, with
  references such as `fake-001` and emails such as `member-001@example.com`,
  without sending them a notice, and describes the result for a person. A
  customer whose reference or member is already enrolled is left as it is, so
  running it again creates only the missing ones. Used by `seed_members/2`
  and the Mix task.
  """
  @spec register_fake_members(String.t(), pos_integer()) ::
          {:ok, String.t()} | {:error, String.t()}
  def register_fake_members(partner_id, count) when is_integer(count) and count > 0 do
    case Partners.fetch_partner(partner_id) do
      {:ok, partner} -> {:ok, partner.public_id |> enrol_fake_members(count) |> describe_seed()}
      {:error, :not_found} -> {:error, "The partner does not exist"}
    end
  end

  @spec enrol_fake_members(String.t(), pos_integer()) :: seed_result()
  defp enrol_fake_members(partner_id, count) do
    Enum.reduce(1..count, %{created: 0, existing: 0}, fn number, totals ->
      case Members.enrol(partner_id, fake_member(number), Actor.seed(), notify: false) do
        {:ok, _enrolment} ->
          Map.update!(totals, :created, &(&1 + 1))

        {:error, reason} when reason in [:customer_reference_taken, :already_enrolled] ->
          Map.update!(totals, :existing, &(&1 + 1))
      end
    end)
  end

  defp describe_seed(%{created: created, existing: existing}),
    do: "Created #{created} fake members; #{existing} already existed"

  defp fake_member(number) do
    first = Enum.at(@first_names, rem(number - 1, length(@first_names)))
    last = Enum.at(@last_names, rem(div(number - 1, length(@first_names)), length(@last_names)))
    suffix = number |> Integer.to_string() |> String.pad_leading(3, "0")

    %{
      customer_reference: "fake-#{suffix}",
      name: "#{first} #{last} #{suffix}",
      email: "member-#{suffix}@example.com"
    }
  end
end
