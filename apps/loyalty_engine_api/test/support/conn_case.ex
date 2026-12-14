defmodule LoyaltyEngineApi.ConnCase do
  @moduledoc """
  Test case for tests that make HTTP requests to the endpoint. Each test gets a
  `conn` and verified routes, and always starts a SQL sandbox owner through
  `LoyaltyEngine.DataCase`, so it needs the test database. Tests that do not
  need a connection or the database should use `ExUnit.Case`.
  """

  use ExUnit.CaseTemplate

  alias OpenApiSpex.Plug.PutApiSpec
  alias OpenApiSpex.TestAssertions

  using do
    quote do
      @endpoint LoyaltyEngineApi.Endpoint

      use LoyaltyEngineApi, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import LoyaltyEngineApi.ConnCase
    end
  end

  @doc """
  Asserts that a response matches the schema that the OpenAPI document of its
  controller action declares for its status (D40). Responses sent before a
  controller runs, such as a `415` of the endpoint, have no operation.
  """
  def assert_documented(%Plug.Conn{private: %{phoenix_controller: controller}} = conn) do
    if function_exported?(controller, :open_api_operation, 1) do
      %{operationId: operation_id} = controller.open_api_operation(conn.private.phoenix_action)

      conn
      |> PutApiSpec.call(LoyaltyEngineApi.ApiSpec)
      |> TestAssertions.assert_operation_response(operation_id)
    end

    conn
  end

  def assert_documented(conn), do: conn

  @doc """
  Enrols a customer of the partner, the demo partner by default, and returns
  the member's and their wallet's public ids (D46). The test stubs the member,
  partner, and wallet ports and the enrolment notifier with their adapters.
  """
  def enrol_member!(attrs, partner_id \\ LoyaltyEngine.Partners.demo_partner_id()) do
    attrs = Map.put_new(attrs, :customer_reference, "C-" <> attrs.email)

    {:ok, enrolment} =
      LoyaltyEngine.Members.enrol(partner_id, attrs, LoyaltyEngine.TestActors.test_actor())

    member_id = enrolment.member.public_id

    %{^member_id => [wallet]} =
      LoyaltyEngine.Ledger.list_wallets_by_members(partner_id, [member_id])

    %{member_id: member_id, wallet_id: wallet.public_id}
  end

  @doc """
  Signs in a new operator with a personal token and returns `conn` with it in
  `Authorization: Bearer` and the demo partner named in `X-Partner-Id`, so
  its requests act for the demo partner (D48, D52).
  Use it as `setup :sign_in_operator` after stubbing the user and personal
  token ports with their adapters.
  """
  def sign_in_operator(%{conn: conn}) do
    email = "operator-#{System.unique_integer([:positive])}@example.com"
    {:ok, user} = LoyaltyEngine.Identity.register_user(%{email: email, operator: true})

    {:ok, %{secret: secret}} =
      LoyaltyEngine.Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    conn =
      conn
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> secret)
      |> Plug.Conn.put_req_header("x-partner-id", LoyaltyEngine.Partners.demo_partner_id())

    %{conn: conn}
  end

  setup tags do
    LoyaltyEngine.DataCase.setup_sandbox(tags)
    LoyaltyEngine.DataCase.stub_audit_log()
    LoyaltyEngine.DataCase.stub_webhooks()
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
