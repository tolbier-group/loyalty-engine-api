defmodule LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.ApiKey
  alias LoyaltyEngine.Infrastructure.Repo

  defp insert!(partner_id, name \\ "Shop") do
    creator = insert_user!("creator-#{System.unique_integer([:positive])}@example.com")

    {:ok, api_key} =
      partner_id
      |> ApiKey.create_changeset(ApiKey.generate(), creator, %{name: name})
      |> ApiKeyStore.insert()

    api_key
  end

  setup do
    %{partner: insert_partner!("Keys Partner"), other: insert_partner!("Keys Other")}
  end

  test "[BE_7_8] stores a key with a public id and finds it as active by its lookup id",
       %{partner: partner} do
    api_key = insert!(partner)

    assert {:ok, _uuid} = Ecto.UUID.cast(api_key.public_id)
    assert ApiKeyStore.fetch_active(api_key.lookup_id) == {:ok, api_key}
    assert ApiKeyStore.fetch_active("unknown") == {:error, :not_found}
  end

  test "[BE_7_8] lists only the partner's keys, oldest first", %{partner: partner, other: other} do
    first = insert!(partner, "First")
    second = insert!(partner, "Second")
    insert!(other)

    assert ApiKeyStore.list(partner) == [first, second]
  end

  test "[BE_7_8] revokes a key of the partner once, and a revoked key is not active",
       %{partner: partner, other: other} do
    api_key = insert!(partner)
    revoked_at = ~U[2026-12-08 10:00:00.000000Z]

    assert ApiKeyStore.revoke(other, api_key.public_id, revoked_at, nil) == {:error, :not_found}

    assert {:ok, %ApiKey{revoked_at: ^revoked_at}} =
             ApiKeyStore.revoke(partner, api_key.public_id, revoked_at, nil)

    assert {:ok, %ApiKey{revoked_at: ^revoked_at}} =
             ApiKeyStore.revoke(partner, api_key.public_id, DateTime.utc_now(), nil)

    assert ApiKeyStore.fetch_active(api_key.lookup_id) == {:error, :not_found}
    assert [%ApiKey{revoked_at: ^revoked_at}] = ApiKeyStore.list(partner)
  end

  test "[BE_7_8] records the time a key was used", %{partner: partner} do
    api_key = insert!(partner)
    used_at = ~U[2026-12-08 11:00:00.000000Z]

    assert ApiKeyStore.touch(api_key, used_at) == :ok
    assert {:ok, %ApiKey{last_used_at: ^used_at}} = ApiKeyStore.fetch_active(api_key.lookup_id)
  end

  test "[BE_7_8] the table rejects a repeated lookup id and an unknown partner",
       %{partner: partner} do
    api_key = insert!(partner)

    insert = fn partner_id, lookup_id ->
      error_code(
        "INSERT INTO identity.api_keys " <>
          "(public_id, partner_id, lookup_id, secret_hash, name, created_by_user_id, inserted_at) " <>
          "VALUES (gen_random_uuid(), $1, $2, 'x', 'Shop', $3, now())",
        [Ecto.UUID.dump!(partner_id), lookup_id, Ecto.UUID.dump!(api_key.created_by_user_id)]
      )
    end

    assert insert.(partner, api_key.lookup_id) == :unique_violation
    assert insert.(Ecto.UUID.generate(), "fresh") == :foreign_key_violation
  end

  test "[BE_8_17] archives a revoked key of the partner, which leaves its list for good",
       %{partner: partner, other: other} do
    kept = insert!(partner, "Kept")
    api_key = insert!(partner)
    now = ~U[2026-12-08 12:00:00.000000Z]

    assert ApiKeyStore.archive(partner, api_key.public_id, now) == {:error, :active}

    {:ok, _revoked} = ApiKeyStore.revoke(partner, api_key.public_id, now, nil)
    assert ApiKeyStore.archive(other, api_key.public_id, now) == {:error, :not_found}

    assert {:ok, %ApiKey{archived_at: ^now}} =
             ApiKeyStore.archive(partner, api_key.public_id, now)

    assert ApiKeyStore.list(partner) == [kept]
    assert ApiKeyStore.archive(partner, api_key.public_id, now) == {:error, :not_found}
    assert ApiKeyStore.revoke(partner, api_key.public_id, now, nil) == {:error, :not_found}
  end

  test "[BE_11_3] stores the address ranges of a new key, and none by default", %{
    partner: partner
  } do
    {:ok, restricted} =
      partner
      |> ApiKey.create_changeset(ApiKey.generate(), insert_user!("ranges.t03@example.com"), %{
        name: "Shop",
        allowed_ips: ["203.0.113.0/24"]
      })
      |> ApiKeyStore.insert()

    assert {:ok, %ApiKey{allowed_ips: ["203.0.113.0/24"]}} =
             ApiKeyStore.fetch_active(restricted.lookup_id)

    assert %ApiKey{allowed_ips: []} = insert!(partner)
  end

  test "[BE_11_3] replaces the address ranges of an active key of the partner",
       %{partner: partner, other: other} do
    api_key = insert!(partner)
    ranges = ["203.0.113.0/24", "2001:db8::/32"]

    assert ApiKeyStore.update_allowed_ips(other, api_key.public_id, ranges) ==
             {:error, :not_found}

    assert {:ok, %ApiKey{allowed_ips: ^ranges}} =
             ApiKeyStore.update_allowed_ips(partner, api_key.public_id, ranges)

    assert {:ok, %ApiKey{allowed_ips: ^ranges}} = ApiKeyStore.fetch_active(api_key.lookup_id)

    {:ok, _revoked} = ApiKeyStore.revoke(partner, api_key.public_id, DateTime.utc_now(), nil)

    assert ApiKeyStore.update_allowed_ips(partner, api_key.public_id, []) ==
             {:error, :revoked}
  end

  test "[BE_11_3] the table keeps at most 20 address ranges of a key", %{partner: partner} do
    api_key = insert!(partner)

    sql =
      "UPDATE identity.api_keys SET allowed_ips = array_fill('203.0.113.0/24'::text, ARRAY[$1::int]) " <>
        "WHERE id = $2"

    assert %{num_rows: 1} = Repo.query!(sql, [20, api_key.id])
    assert error_code(sql, [21, api_key.id]) == :check_violation
  end

  test "[BE_11_5] the table requires the user who created a key", %{partner: partner} do
    assert error_code(
             "INSERT INTO identity.api_keys (public_id, partner_id, lookup_id, secret_hash, name, inserted_at) " <>
               "VALUES (gen_random_uuid(), $1, 'no-creator', 'x', 'Shop', now())",
             [Ecto.UUID.dump!(partner)]
           ) == :not_null_violation
  end
end
