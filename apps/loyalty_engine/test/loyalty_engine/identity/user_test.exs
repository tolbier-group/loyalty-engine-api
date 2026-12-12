defmodule LoyaltyEngine.Identity.UserTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Identity.User

  test "[RM_7_5] a registration trims the email and is not an operator by default" do
    changeset = User.registration_changeset(%{email: "  ada.t07@example.com "})

    assert changeset.valid?
    assert Ecto.Changeset.get_field(changeset, :email) == "ada.t07@example.com"
    assert Ecto.Changeset.get_field(changeset, :operator) == false
  end

  test "[RM_7_5] a registration requires an email with a basic format" do
    assert User.error_codes(User.registration_changeset(%{})) == %{email: :required}

    assert User.error_codes(User.registration_changeset(%{email: "ada"})) ==
             %{email: :invalid_format}

    assert User.error_codes(User.registration_changeset(%{email: "ada\0.t07@example.com"})) ==
             %{email: :invalid_format}
  end

  test "[RM_7_5] a registration treats input that is not a map as empty" do
    assert User.error_codes(User.registration_changeset("ada.t07@example.com")) == %{
             email: :required
           }
  end

  test "[RM_7_5] an operator has the operator role, and another user no role yet" do
    assert User.roles(%User{operator: true, user_members: []}) == [:operator]
    assert User.roles(%User{operator: false, user_members: []}) == []
  end

  test "[RM_7_6] a user linked to a partner is a partner user, and can also be an operator" do
    partner = "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"

    assert User.roles(%User{partner_id: partner, user_members: []}) == [:partner_user]

    assert User.roles(%User{operator: true, partner_id: partner, user_members: []}) == [
             :operator,
             :partner_user
           ]
  end

  test "[RM_7_6] a registration keeps the partner of a partner user" do
    partner = "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"
    changeset = User.registration_changeset(%{email: "ada.t07@example.com", partner_id: partner})

    assert Ecto.Changeset.get_field(changeset, :partner_id) == partner

    assert User.error_codes(User.registration_changeset(%{email: "a.t07@b.co", partner_id: "42"})) ==
             %{partner_id: :invalid_format}
  end

  test "[RM_9_8] validates an email alone as in a registration, anything but a string as missing" do
    valid = User.email_changeset("  ada.t07@example.com ")

    assert valid.valid?
    assert Ecto.Changeset.get_field(valid, :email) == "ada.t07@example.com"

    for missing <- [nil, " ", 42, %{}] do
      assert User.error_codes(User.email_changeset(missing)) == %{email: :required}
    end

    for malformed <- ["ada", "ada\0.t07@example.com"] do
      assert User.error_codes(User.email_changeset(malformed)) == %{email: :invalid_format}
    end
  end
end
