defmodule LoyaltyEngine.ChangesByActorTest do
  # Every facade function that changes state takes who acts, as
  # `LoyaltyEngine.Audit.Actor`, and its use case records the change in the
  # audit log (D74).
  use ExUnit.Case, async: true

  @moduletag :unit

  @changes [
    {LoyaltyEngine.Members, :enrol, 4},
    {LoyaltyEngine.Members, :rename, 3},
    {LoyaltyEngine.Ledger, :earn_points, 4},
    {LoyaltyEngine.Ledger, :redeem_points, 4},
    {LoyaltyEngine.Ledger, :reverse_transaction, 3},
    {LoyaltyEngine.Identity, :create_personal_token, 3},
    {LoyaltyEngine.Identity, :revoke_personal_token, 3},
    {LoyaltyEngine.Identity, :create_api_key, 4},
    {LoyaltyEngine.Identity, :set_api_key_allowed_ips, 5},
    {LoyaltyEngine.Identity, :revoke_api_key, 4},
    {LoyaltyEngine.Identity, :archive_api_key, 4},
    {LoyaltyEngine.Identity, :invite_operator, 3},
    {LoyaltyEngine.Identity, :revoke_operator, 3},
    {LoyaltyEngine.Partners, :onboard, 3},
    {LoyaltyEngine.Partners, :invite_user, 4},
    {LoyaltyEngine.Webhooks, :put_endpoint, 3},
    {LoyaltyEngine.Webhooks, :rotate_secret, 2},
    {LoyaltyEngine.Webhooks, :redeliver_event, 3},
    {LoyaltyEngine.Imports, :accept_file, 3}
  ]

  test "[BE_11_27] each facade function that changes state takes the actor" do
    assert Enum.reject(@changes, &takes_actor?/1) == []
  end

  test "[BE_11_27] each listed function exists" do
    assert Enum.reject(@changes, fn {facade, name, arity} ->
             Code.ensure_loaded!(facade)
             function_exported?(facade, name, arity)
           end) == []
  end

  test "[BE_11_27] only the seed of fake members acts as the seed" do
    assert users_of("Actor.seed()") == ["apps/loyalty_engine/lib/loyalty_engine/release.ex"]
  end

  test "[BE_11_29] only the release's onboarding acts as the release" do
    assert users_of("Actor.release()") == ["apps/loyalty_engine/lib/loyalty_engine/release.ex"]
  end

  test "[BE_11_30] only the use cases record the audit log, no controller" do
    users = users_of("Audit.record_with(")

    assert users != []
    assert Enum.reject(users, &String.contains?(&1, "/use_cases/")) == []
  end

  # The source files of the applications that use the code.
  defp users_of(code) do
    root = Path.expand("../../../..", __DIR__)

    root
    |> Path.join("apps/*/lib/**/*.ex")
    |> Path.wildcard()
    |> Enum.filter(&(&1 |> File.read!() |> String.contains?(code)))
    |> Enum.map(&Path.relative_to(&1, root))
  end

  defp takes_actor?({facade, name, arity}) do
    {:ok, specs} = Code.Typespec.fetch_specs(facade)

    specs
    |> Enum.filter(&match?({{^name, ^arity}, _clauses}, &1))
    |> Enum.flat_map(fn {_function, clauses} -> clauses end)
    |> Enum.any?(fn {:type, _line, :fun, [{:type, _, :product, arguments}, _result]} ->
      Enum.any?(arguments, &actor?/1)
    end)
  end

  # Any actor, or a user or a key, as an import's upload takes.
  defp actor?(
         {:remote_type, _line, [{:atom, _, LoyaltyEngine.Audit.Actor}, {:atom, _, type}, []]}
       )
       when type in [:t, :identified],
       do: true

  defp actor?(_type), do: false
end
