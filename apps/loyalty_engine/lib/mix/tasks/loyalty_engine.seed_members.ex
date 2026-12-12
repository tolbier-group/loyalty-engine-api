defmodule Mix.Tasks.LoyaltyEngine.SeedMembers do
  @shortdoc "Enrols fake customers of a partner, 100 by default"

  @moduledoc """
  Enrols fake customers of the partner of a public id, with their wallets and
  without notices, for trying the API and the web client with a full members
  list. Customers already enrolled are kept, so running it again creates only
  the missing ones.

      mix loyalty_engine.seed_members --partner PARTNER_ID
      mix loyalty_engine.seed_members --partner PARTNER_ID --count 20

  A release has no Mix; it runs `LoyaltyEngine.Release.seed_members/2`.
  """

  use Mix.Task
  use Boundary, classify_to: LoyaltyEngine

  alias LoyaltyEngine.Release

  @default_count 100

  @requirements ["app.start"]

  @impl true
  @spec run([String.t()]) :: :ok
  def run(args) do
    case OptionParser.parse(args, strict: [partner: :string, count: :integer]) do
      {opts, [], []} -> seed(opts[:partner], Keyword.get(opts, :count, @default_count))
      _usage -> usage()
    end
  end

  defp seed(partner_id, count) when is_binary(partner_id) and count > 0,
    do: partner_id |> Release.register_fake_members(count) |> report()

  defp seed(_partner_id, _count), do: usage()

  defp report({:ok, message}), do: Mix.shell().info(message)
  defp report({:error, message}), do: Mix.raise(message)

  @spec usage() :: no_return()
  defp usage,
    do:
      Mix.raise(
        "Usage: mix loyalty_engine.seed_members --partner PARTNER_ID [--count N], with N above 0"
      )
end
