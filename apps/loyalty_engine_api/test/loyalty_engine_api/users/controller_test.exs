defmodule LoyaltyEngineApi.Users.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Infrastructure.Repo

  @media_type "application/vnd.api+json"

  setup do
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)
    {:ok, user} = Identity.register_user(%{email: "ada.t36@example.com"})
    {:ok, %{user: ^user, session_token: session}} = sign_in_directly(user)
    {:ok, user: user, session: session}
  end

  # A session without the emailed link, which the sessions tests cover.
  defp sign_in_directly(user) do
    {secret, hash} = Identity.UserToken.generate()
    :ok = TokenStore.insert_session(user, hash)
    {:ok, %{user: user, session_token: secret}}
  end

  defp with_cookie(session), do: put_req_cookie(build_conn(), "le_session", session)

  defp with_bearer(secret),
    do: put_req_header(build_conn(), "authorization", "Bearer #{secret}")

  defp csrf(session_conn) do
    session_conn
    |> get(~p"/api/v1/me")
    |> json_response(200, @media_type)
    |> get_in(["meta", "csrfToken"])
  end

  defp create_token(conn, name, attributes \\ %{}) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/me/tokens", %{
      "data" => %{"type" => "personalTokens", "attributes" => Map.put(attributes, "name", name)}
    })
  end

  defp expiry(attributes) do
    {:ok, expires_at, 0} = DateTime.from_iso8601(attributes["expiresAt"])
    expires_at
  end

  describe "GET /api/v1/me" do
    test "[BE_7_5] returns the user of the session cookie, their roles, and a CSRF token",
         %{user: user, session: session} do
      conn = get(with_cookie(session), ~p"/api/v1/me")

      assert %{"data" => data, "meta" => %{"csrfToken" => csrf}} =
               json_response(conn, 200, @media_type)

      assert data == %{
               "type" => "users",
               "id" => user.public_id,
               "attributes" => %{"email" => "ada.t36@example.com", "roles" => []},
               "links" => %{"self" => "/api/v1/me"}
             }

      assert is_binary(csrf)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert_documented(conn)
    end

    test "[BE_7_5] answers 401 without credentials, or with unknown ones" do
      for conn <- [build_conn(), with_cookie("unknown"), with_bearer("le_pat_unknown")] do
        response = get(conn, ~p"/api/v1/me")

        assert [%{"code" => "unauthenticated"}] =
                 json_response(response, 401, @media_type)["errors"]

        assert get_resp_header(response, "www-authenticate") == ["Bearer"]
        assert_documented(response)
      end
    end

    test "[BE_7_5] an invalid bearer token does not fall back to the session cookie",
         %{session: session} do
      conn =
        session |> with_cookie() |> put_req_header("authorization", "Bearer le_pat_unknown")

      assert get(conn, ~p"/api/v1/me").status == 401
    end
  end

  describe "personal tokens" do
    test "[BE_7_5] creates a token whose secret is shown once and authenticates the user",
         %{user: user, session: session} do
      conn =
        session |> with_cookie() |> put_req_header("x-csrf-token", csrf(with_cookie(session)))

      created = create_token(conn, "CLI")

      assert %{"data" => %{"id" => id, "attributes" => attributes}} =
               json_response(created, 201, @media_type)

      assert %{"name" => "CLI", "token" => "le_pat_" <> _ = secret, "insertedAt" => _} =
               attributes

      assert get_resp_header(created, "location") == ["/api/v1/me/tokens/#{id}"]
      assert_documented(created)

      me = secret |> with_bearer() |> get(~p"/api/v1/me") |> json_response(200, @media_type)
      assert me["data"]["id"] == user.public_id
      refute Map.has_key?(me, "meta")

      listed = conn |> get(~p"/api/v1/me/tokens") |> json_response(200, @media_type)
      assert [%{"id" => ^id, "attributes" => listed_attributes}] = listed["data"]
      refute Map.has_key?(listed_attributes, "token")
    end

    test "[BE_7_5] a bearer token manages tokens without a CSRF token" do
      {:ok, user} = Identity.register_user(%{email: "grace.t36@example.com"})

      {:ok, %{secret: secret}} =
        Identity.create_personal_token(
          user,
          %{name: "CLI"},
          LoyaltyEngine.TestActors.test_actor()
        )

      created = create_token(with_bearer(secret), "httpyac")

      assert json_response(created, 201, @media_type)
      listed = secret |> with_bearer() |> get(~p"/api/v1/me/tokens")
      assert listed |> json_response(200, @media_type) |> Map.fetch!("data") |> length() == 2
      assert_documented(listed)
    end

    test "[BE_7_5] revokes a token of the user, and answers 404 for any other",
         %{session: session} do
      {:ok, grace} = Identity.register_user(%{email: "grace.t36@example.com"})

      {:ok, %{token: other}} =
        Identity.create_personal_token(
          grace,
          %{name: "CLI"},
          LoyaltyEngine.TestActors.test_actor()
        )

      conn =
        session |> with_cookie() |> put_req_header("x-csrf-token", csrf(with_cookie(session)))

      id =
        conn |> create_token("CLI") |> json_response(201, @media_type) |> get_in(["data", "id"])

      revoked = delete(conn, ~p"/api/v1/me/tokens/#{id}")
      assert revoked.status == 204

      for unknown <- [id, other.public_id, "42"] do
        response = delete(conn, ~p"/api/v1/me/tokens/#{unknown}")
        assert [%{"code" => "not_found"}] = json_response(response, 404, @media_type)["errors"]
        assert_documented(response)
      end
    end

    test "[BE_7_5] answers 422 for a token without a name", %{session: session} do
      conn =
        session |> with_cookie() |> put_req_header("x-csrf-token", csrf(with_cookie(session)))

      response = create_token(conn, " ")

      assert [%{"code" => "required", "source" => %{"pointer" => "/data/attributes/name"}}] =
               json_response(response, 422, @media_type)["errors"]

      assert_documented(response)
    end

    test "[BE_7_5] a cookie needs the CSRF token to create a token", %{session: session} do
      response = session |> with_cookie() |> create_token("CLI")

      assert [%{"code" => "invalid_csrf_token"}] =
               json_response(response, 403, @media_type)["errors"]

      assert_documented(response)
    end

    test "[BE_11_4] a token expires after 24 hours, or the days asked, which the list shows",
         %{session: session} do
      conn =
        session |> with_cookie() |> put_req_header("x-csrf-token", csrf(with_cookie(session)))

      before = DateTime.utc_now()
      day = conn |> create_token("CLI") |> json_response(201, @media_type)

      month =
        conn |> create_token("CI", %{"expiresInDays" => 30}) |> json_response(201, @media_type)

      assert DateTime.diff(expiry(day["data"]["attributes"]), before, :hour) == 24
      assert DateTime.diff(expiry(month["data"]["attributes"]), before, :day) == 30

      listed = conn |> get(~p"/api/v1/me/tokens") |> json_response(200, @media_type)

      assert Enum.map(listed["data"], &expiry(&1["attributes"])) ==
               Enum.map([day, month], &expiry(&1["data"]["attributes"]))
    end

    test "[BE_11_4] answers 422 for a validity that is not a whole number of days from 1 to 30",
         %{session: session} do
      conn =
        session |> with_cookie() |> put_req_header("x-csrf-token", csrf(with_cookie(session)))

      for days <- [0, 31, 1.5, "7"] do
        response = create_token(conn, "CLI", %{"expiresInDays" => days})

        assert [
                 %{
                   "code" => "out_of_range",
                   "detail" => "expiresInDays is not a whole number from 1 to 30",
                   "source" => %{"pointer" => "/data/attributes/expiresInDays"}
                 }
               ] = json_response(response, 422, @media_type)["errors"]
      end
    end

    test "[BE_11_4] an expired token answers 401" do
      {:ok, user} = Identity.register_user(%{email: "grace.t36@example.com"})

      {:ok, %{token: token, secret: secret}} =
        Identity.create_personal_token(
          user,
          %{name: "CLI"},
          LoyaltyEngine.TestActors.test_actor()
        )

      Repo.query!(
        "UPDATE identity.users_tokens SET expires_at = now() WHERE public_id = $1",
        [Ecto.UUID.dump!(token.public_id)]
      )

      response = secret |> with_bearer() |> get(~p"/api/v1/me")

      assert [%{"code" => "unauthenticated"}] =
               json_response(response, 401, @media_type)["errors"]
    end
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
