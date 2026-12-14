defmodule LoyaltyEngineApi.Sessions.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.SignInLinkSenderMock

  @media_type "application/vnd.api+json"
  @cookie "le_session"

  setup :verify_on_exit!

  setup do
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)
    stub_with_adapter(LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore)
    # Rate limits count per email across tests, so each test has its own user.
    email = "ada-#{System.unique_integer([:positive])}@example.com"
    {:ok, user} = Identity.register_user(%{email: email, operator: true})
    {:ok, user: user, email: email}
  end

  defp request_link(conn \\ client(), email) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/sign-in-links", %{
      "data" => %{"type" => "signInLinks", "attributes" => %{"email" => email}}
    })
  end

  defp sign_in(conn \\ client(), token) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/sessions", %{
      "data" => %{"type" => "sessions", "attributes" => %{"token" => token}}
    })
  end

  # A conn from its own client address, so rate limits of tests do not meet.
  defp client do
    %{build_conn() | remote_ip: {10, :rand.uniform(255), :rand.uniform(255), :rand.uniform(255)}}
  end

  defp emailed_token(email) do
    test = self()

    expect(SignInLinkSenderMock, :deliver, fn _to, link ->
      send(test, {:link, link})
      :ok
    end)

    assert request_link(email).status == 202
    assert_received {:link, "https://app.test/sign-in#token=" <> token}
    token
  end

  describe "POST /api/v1/sign-in-links" do
    test "[BE_7_5] answers 202 for a known email and emails a link", %{email: email} do
      emailed_token(email)
    end

    test "[BE_7_5] answers the same 202 for an unknown email, sending nothing", %{email: email} do
      stub(SignInLinkSenderMock, :deliver, fn _to, _link -> :ok end)

      known = request_link(email)
      unknown = request_link("nobody.t34@example.com")

      assert unknown.status == 202
      assert json_response(unknown, 202, @media_type) == json_response(known, 202, @media_type)
      assert_documented(unknown)
    end

    test "[BE_7_5] answers 422 required without an email" do
      conn = request_link(nil)

      assert [%{"code" => "required", "source" => %{"pointer" => "/data/attributes/email"}}] =
               json_response(conn, 422, @media_type)["errors"]

      assert_documented(conn)
    end

    test "[BE_7_5] answers 429 after 5 requests for an email in an hour" do
      stub(SignInLinkSenderMock, :deliver, fn _to, _link -> :ok end)
      email = "Ada-#{System.unique_integer([:positive])}@example.com"

      for _attempt <- 1..5, do: assert(request_link(email).status == 202)

      conn = request_link(String.downcase(email))
      assert [%{"code" => "too_many_requests"}] = json_response(conn, 429, @media_type)["errors"]
      assert [retry_after] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry_after) > 0
      assert_documented(conn)
    end

    test "[BE_7_5] answers 429 after 20 requests from an address in an hour" do
      conn = client()

      for n <- 1..20,
          do:
            assert(
              request_link(conn, "nobody-#{n}-#{System.unique_integer()}@example.com").status ==
                202
            )

      assert request_link(conn, "nobody.t34@example.com").status == 429
    end
  end

  describe "POST /api/v1/sessions" do
    test "[BE_7_5] signs in with the emailed token, setting the session cookie",
         %{user: user, email: email} do
      token = emailed_token(email)

      conn = sign_in(token)

      assert %{"data" => data, "meta" => %{"csrfToken" => csrf}} =
               json_response(conn, 201, @media_type)

      assert data["id"] == user.public_id
      assert data["attributes"] == %{"email" => email, "roles" => ["operator"]}
      assert is_binary(csrf)

      cookie = conn.resp_cookies[@cookie]
      assert cookie.http_only and cookie.secure and cookie.same_site == "Lax"
      assert cookie.max_age == 60 * 24 * 60 * 60
      assert_documented(conn)
    end

    test "[BE_7_5] answers 401 for a used, unknown, or missing token", %{email: email} do
      token = emailed_token(email)
      assert sign_in(token).status == 201

      for token <- [token, "unknown", nil] do
        conn = sign_in(token)

        assert [%{"code" => "invalid_sign_in_link"}] =
                 json_response(conn, 401, @media_type)["errors"]

        assert_documented(conn)
      end
    end
  end

  describe "POST /api/v1/sessions with a demo link" do
    test "[BE_8_21] signs in any number of times, recording each in the audit log",
         %{user: user, email: email} do
      {:ok, %{url: "https://app.test/sign-in#token=" <> token}} = Identity.create_demo_link(email)

      for _time <- 1..2 do
        assert %{"data" => %{"id" => id}} = token |> sign_in() |> json_response(201, @media_type)
        assert id == user.public_id
      end

      emailed_token(email) |> sign_in() |> json_response(201, @media_type)

      {:ok, %{secret: secret}} =
        Identity.create_personal_token(
          user,
          %{name: "tests"},
          LoyaltyEngine.TestActors.test_actor()
        )

      %{"data" => entries} =
        client()
        |> put_req_header("authorization", "Bearer " <> secret)
        |> get(~p"/api/v1/operator/audit-entries")
        |> json_response(200, @media_type)

      demo_sign_ins =
        Enum.filter(entries, &(&1["attributes"]["action"] == "signed_in_with_demo_link"))

      assert length(demo_sign_ins) == 2

      assert %{
               "actor" => %{"label" => ^email},
               "partner" => nil,
               "details" => %{"email" => ^email}
             } =
               hd(demo_sign_ins)["attributes"]
    end
  end

  describe "DELETE /api/v1/sessions/current" do
    test "[BE_7_5] signs out with the CSRF token, ending the session and its cookie", %{
      email: email
    } do
      %{conn: conn, csrf: csrf} = signed_in(email)

      signed_out =
        conn |> put_req_header("x-csrf-token", csrf) |> delete(~p"/api/v1/sessions/current")

      assert signed_out.status == 204
      assert signed_out.resp_cookies[@cookie].max_age == 0
      assert conn |> get(~p"/api/v1/me") |> json_response(401, @media_type)
    end

    test "[BE_7_5] answers 403 without the CSRF token of the session, keeping it", %{email: email} do
      %{conn: conn} = signed_in(email)

      for headers <- [[], [{"x-csrf-token", "forged"}]] do
        conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_req_header(c, k, v) end)
        response = delete(conn, ~p"/api/v1/sessions/current")

        assert [%{"code" => "invalid_csrf_token", "source" => %{"header" => "X-CSRF-Token"}}] =
                 json_response(response, 403, @media_type)["errors"]
      end

      assert conn |> get(~p"/api/v1/me") |> json_response(200, @media_type)
    end

    test "[BE_7_5] answers 401 without a session" do
      conn = delete(client(), ~p"/api/v1/sessions/current")

      assert [%{"code" => "unauthenticated"}] = json_response(conn, 401, @media_type)["errors"]
      assert_documented(conn)
    end
  end

  # Signs in and returns a conn that sends the session cookie, and the CSRF token.
  defp signed_in(email) do
    response = sign_in(emailed_token(email))
    %{"meta" => %{"csrfToken" => csrf}} = json_response(response, 201, @media_type)
    %{conn: recycle(response), csrf: csrf}
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
