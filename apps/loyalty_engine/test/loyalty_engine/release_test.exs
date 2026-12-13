defmodule LoyaltyEngine.ReleaseTest do
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import ExUnit.CaptureIO
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Release

  setup do
    # A registered partner gets its webhook endpoint (step 8.7).
    LoyaltyEngine.DataCase.stub_webhooks()

    for store <- [
          LoyaltyEngine.Identity.Adapters.Ecto.UserStore,
          LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
          LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore,
          LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
        ],
        do: stub_with_adapter(store)

    :ok
  end

  test "[BE_7_13] the release commands print their errors and return them" do
    stderr =
      capture_io(:stderr, fn -> assert {:error, _message} = Release.create_user("nope") end)

    assert stderr =~ "Invalid user: email invalid_format"

    stderr =
      capture_io(:stderr, fn ->
        assert {:error, _message} = Release.create_partner("Acme", currency: "DEMO")
      end)

    assert stderr =~ "The currency is already used by another program"
  end

  test "[BE_8_21] the release console prints a new demo link, and deletes it" do
    output =
      capture_io(fn -> assert Release.create_demo_link("demo@example.com") == :ok end)

    assert output =~ "The demo link of the operator demo@example.com"
    assert output =~ "https://app.test/sign-in#token="

    assert capture_io(fn -> assert Release.delete_demo_link("demo@example.com") == :ok end) =~
             "Deleted the demo link of demo@example.com"

    assert capture_io(:stderr, fn -> Release.delete_demo_link("demo@example.com") end) =~
             "No demo link of demo@example.com"
  end
end
