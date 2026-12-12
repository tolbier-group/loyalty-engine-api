defmodule LoyaltyEngine.Identity.Adapters.Swoosh.SignInMailerTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  import Swoosh.TestAssertions

  alias LoyaltyEngine.Identity.Adapters.Swoosh.SignInMailer

  test "[RM_7_5] emails the sign-in link to the user" do
    link = "https://app.test/sign-in#token=abc"

    assert SignInMailer.deliver("ada.t06@example.com", link) == :ok

    assert_email_sent(fn email ->
      assert email.to == [{"", "ada.t06@example.com"}]
      assert email.from == {"Loyalty Engine", "sign-in@mail.test"}
      assert email.subject == "Sign in to Loyalty Engine"
      assert email.text_body =~ link
      assert email.text_body =~ "15 minutes"
    end)
  end

  test "[RM_8_20] emails a new operator their invitation, valid for 7 days" do
    link = "https://app.test/sign-in#token=abc"

    assert SignInMailer.deliver_operator_invitation("grace.t06@example.com", link) == :ok

    assert_email_sent(fn email ->
      assert email.to == [{"", "grace.t06@example.com"}]
      assert email.subject == "You are invited to operate Loyalty Engine"
      assert email.text_body =~ link
      assert email.text_body =~ "7 days"
    end)
  end
end
