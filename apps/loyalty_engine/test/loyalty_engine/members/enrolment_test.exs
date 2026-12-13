defmodule LoyaltyEngine.Members.EnrolmentTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Members.Enrolment

  @partner "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"
  @valid %{customer_reference: "C-1", name: "Ada", email: "ada.t15@example.com"}

  # "e" followed by a combining acute accent: one grapheme, two code points.
  @decomposed_e "é"

  defp validate(attrs) do
    changeset = Enrolment.enrolment_changeset(@partner, attrs)

    if changeset.valid?,
      do:
        {:ok,
         changeset
         |> Ecto.Changeset.apply_changes()
         |> Map.take([:partner_id, :customer_reference, :name, :email])},
      else: {:error, {:invalid, Enrolment.error_codes(changeset)}}
  end

  test "[BE_7_7] accepts a valid enrolment for the partner and trims spaces" do
    assert validate(%{
             customer_reference: " C-1 ",
             name: "  Ada Lovelace ",
             email: " ada.t15@example.com "
           }) ==
             {:ok,
              %{
                partner_id: @partner,
                customer_reference: "C-1",
                name: "Ada Lovelace",
                email: "ada.t15@example.com"
              }}
  end

  test "[BE_7_7] requires the customer reference, the name, and the email" do
    assert validate(%{}) ==
             {:error,
              {:invalid, %{customer_reference: :required, name: :required, email: :required}}}
  end

  test "[BE_7_7] treats blank values as missing" do
    assert validate(%{customer_reference: " ", name: "   ", email: ""}) ==
             {:error,
              {:invalid, %{customer_reference: :required, name: :required, email: :required}}}
  end

  test "[BE_7_7] rejects input that is not a map" do
    assert validate("Ada") ==
             {:error,
              {:invalid, %{customer_reference: :required, name: :required, email: :required}}}
  end

  for field <- [:customer_reference, :name] do
    test "[BE_7_7] accepts a #{field} of 100 code points, as the database counts them" do
      value = String.duplicate(@decomposed_e, 50)

      assert {:ok, %{unquote(field) => ^value}} = validate(%{@valid | unquote(field) => value})
    end

    test "[BE_7_7] rejects a #{field} of 101 code points with too_long" do
      value = String.duplicate(@decomposed_e, 50) <> "a"

      assert validate(%{@valid | unquote(field) => value}) ==
               {:error, {:invalid, %{unquote(field) => :too_long}}}
    end
  end

  for email <- ["ada", "ada@", "@example.com", "ada@example", "ada lovelace.t15@example.com"] do
    test "[BE_7_7] rejects #{inspect(email)} as email" do
      assert validate(%{@valid | email: unquote(email)}) ==
               {:error, {:invalid, %{email: :invalid_format}}}
    end
  end

  test "[BE_7_7] rejects values that are not strings and NUL characters with invalid_format" do
    assert validate(%{customer_reference: 42, name: "Ada\0", email: "ada\0.t15@example.com"}) ==
             {:error,
              {:invalid,
               %{
                 customer_reference: :invalid_format,
                 name: :invalid_format,
                 email: :invalid_format
               }}}
  end

  test "[BE_7_7] declares the partner's unique customer reference and member indexes" do
    changeset = Enrolment.enrolment_changeset(@partner, @valid)

    assert [
             %{
               constraint: "enrolments_partner_id_member_id_index",
               field: :member_id,
               type: :unique
             },
             %{
               constraint: "enrolments_partner_id_customer_reference_index",
               field: :customer_reference,
               type: :unique
             }
           ] = changeset.constraints
  end
end
