defmodule LoyaltyEngine.Audit.Actor do
  @moduledoc """
  Who makes a change, as every facade function that changes state takes it
  and the audit log records it (D57): a user or an API key, by public id,
  with its email or name as a label, or a system actor that this module
  declares, with a fixed id of its own, for a change that no user or key
  makes. Each system actor serves one job or task, and only it uses it.
  """

  @typedoc "A user or an API key, by public id, with its email or name."
  @type identified :: {:user | :api_key, Ecto.UUID.t(), String.t()}

  @typedoc "A system actor declared here, by its fixed id, with its name."
  @type system :: {:system, Ecto.UUID.t(), String.t()}

  @typedoc "Who makes a change."
  @type t :: identified() | system()

  @seed_id "92869ea7-2f98-4aed-b7d7-85811bb4b1ab"
  @release_id "416961ca-b943-4d8a-b898-4a4b1770481a"

  @doc """
  The actor of `Release.seed_members/2`, which enrols fake members for a
  demo. Nothing else acts as it.
  """
  @spec seed() :: system()
  def seed, do: {:system, @seed_id, "seed"}

  @doc """
  The actor of `Release.register_partner/2`, which onboards a partner from
  the console of a release or a Mix task, where no one signs in, such as the
  first partner of the platform. Nothing else acts as it.
  """
  @spec release() :: system()
  def release, do: {:system, @release_id, "release"}
end
