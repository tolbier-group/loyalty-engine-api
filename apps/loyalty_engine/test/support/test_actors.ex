defmodule LoyaltyEngine.TestActors do
  @moduledoc """
  The actor of the tests that need one but test nothing about it: a user,
  so the change takes the path of an ordinary request (D57). Both
  applications' tests use it, so it is a top-level boundary, unchecked like
  `DataCase`.
  """

  use Boundary, top_level?: true, check: [in: false, out: false]

  @doc "A user, by a fixed public id, with its email."
  def test_actor, do: {:user, "bc56ceff-65c0-453e-9426-c6d4a5b27ae8", "test@example.com"}

  @doc """
  A user of its own, inserted, for a change that records who made it, such as
  a movement, whose user must exist (D52).
  """
  def user! do
    email = "actor.#{System.unique_integer([:positive])}@example.com"
    {:user, LoyaltyEngine.SqlConstraints.insert_user!(email), email}
  end
end
