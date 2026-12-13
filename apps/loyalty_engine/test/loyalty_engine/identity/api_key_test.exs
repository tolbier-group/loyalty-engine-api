defmodule LoyaltyEngine.Identity.ApiKeyTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Identity.ApiKey

  @partner "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"

  test "[BE_7_8] generates le_live_<lookup id>_<secret> and the hash of the whole secret" do
    %{secret: secret, lookup_id: lookup_id, secret_hash: secret_hash} = ApiKey.generate()

    assert secret =~ ~r/\Ale_live_[a-z2-7]{16}_[A-Za-z0-9_-]{43}\z/
    assert String.starts_with?(secret, "le_live_" <> lookup_id <> "_")
    assert secret_hash == :crypto.hash(:sha256, secret)
    refute ApiKey.generate().secret == secret
  end

  test "[BE_7_8] reads the lookup id of a secret, whose random part may contain _" do
    assert ApiKey.lookup_id("le_live_abc_se_cr_et") == {:ok, "abc"}

    for invalid <- ["le_live_abc", "le_live__secret", "le_live_abc_", "le_pat_x", nil, 42] do
      assert ApiKey.lookup_id(invalid) == :error
    end
  end

  test "[BE_7_8] tells an API key from other bearer tokens by its prefix" do
    assert ApiKey.api_key?("le_live_abc_secret")
    refute ApiKey.api_key?("le_pat_secret")
    refute ApiKey.api_key?(nil)
  end

  test "[BE_7_8] matches only the secret whose hash is stored" do
    %{secret: secret, secret_hash: secret_hash} = ApiKey.generate()
    api_key = %ApiKey{secret_hash: secret_hash}

    assert ApiKey.matches?(api_key, secret)
    refute ApiKey.matches?(api_key, secret <> "x")
  end

  test "[BE_7_8] a new key of the partner needs a trimmed name of 1 to 100 characters" do
    generated = ApiKey.generate()
    changeset = ApiKey.create_changeset(@partner, generated, nil, %{name: " Shop "})

    assert changeset.valid?

    assert %ApiKey{partner_id: @partner, name: "Shop"} =
             key = Ecto.Changeset.apply_changes(changeset)

    assert key.lookup_id == generated.lookup_id
    assert key.secret_hash == generated.secret_hash

    for {attrs, error} <- [
          {%{}, :required},
          {%{name: "  "}, :required},
          {"Shop", :required},
          {%{name: String.duplicate("a", 101)}, :too_long},
          {%{name: "Shop\0"}, :invalid_format}
        ] do
      changeset = ApiKey.create_changeset(@partner, generated, nil, attrs)
      assert ApiKey.error_codes(changeset) == %{name: error}
    end
  end

  test "[BE_11_3] a new key may have up to 20 address ranges, kept in canonical form" do
    generated = ApiKey.generate()

    changeset =
      ApiKey.create_changeset(@partner, generated, nil, %{
        name: "Shop",
        allowed_ips: ["203.0.113.7", "2001:DB8::/32"]
      })

    assert changeset.valid?

    assert Ecto.Changeset.apply_changes(changeset).allowed_ips ==
             ["203.0.113.7/32", "2001:db8::/32"]

    changeset = ApiKey.create_changeset(@partner, generated, nil, %{name: "Shop"})
    assert Ecto.Changeset.apply_changes(changeset).allowed_ips == []

    for {allowed_ips, error} <- [
          {["203.0.113.7/24"], :invalid_format},
          {["localhost"], :invalid_format},
          {[42], :invalid_format},
          {"203.0.113.7", :invalid_format},
          {nil, :invalid_format},
          {for(n <- 1..21, do: "203.0.113.#{n}"), :too_long}
        ] do
      changeset =
        ApiKey.create_changeset(@partner, generated, nil, %{
          name: "Shop",
          allowed_ips: allowed_ips
        })

      assert ApiKey.error_codes(changeset) == %{allowed_ips: error}
    end
  end

  test "[BE_11_3] replaces the address ranges of a key, an empty list allowing any address" do
    api_key = %ApiKey{name: "Shop", allowed_ips: ["203.0.113.0/24"]}

    changeset = ApiKey.allowed_ips_changeset(api_key, %{allowed_ips: ["198.51.100.1"]})
    assert changeset.valid?
    assert Ecto.Changeset.apply_changes(changeset).allowed_ips == ["198.51.100.1/32"]

    changeset = ApiKey.allowed_ips_changeset(api_key, %{allowed_ips: []})
    assert Ecto.Changeset.apply_changes(changeset).allowed_ips == []

    for attrs <- [%{}, %{allowed_ips: nil}, %{allowed_ips: ["x"]}, "203.0.113.7"] do
      changeset = ApiKey.allowed_ips_changeset(api_key, attrs)
      assert %{allowed_ips: _error} = ApiKey.error_codes(changeset)
    end
  end

  test "[BE_11_3] a key allows any address without ranges, and only theirs with them" do
    assert ApiKey.allows?(%ApiKey{allowed_ips: []}, {198, 51, 100, 1})
    assert ApiKey.allows?(%ApiKey{allowed_ips: []}, nil)

    restricted = %ApiKey{allowed_ips: ["203.0.113.0/24", "2001:db8::/32"]}

    assert ApiKey.allows?(restricted, {203, 0, 113, 7})
    assert ApiKey.allows?(restricted, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})
    refute ApiKey.allows?(restricted, {198, 51, 100, 1})
    refute ApiKey.allows?(restricted, nil)
  end
end
