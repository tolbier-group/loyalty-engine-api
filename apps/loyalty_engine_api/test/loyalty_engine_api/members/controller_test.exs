defmodule LoyaltyEngineApi.Members.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints, only: [insert_partner!: 1]
  import Swoosh.TestAssertions

  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Ledger.WalletOpenerMock
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

  @media_type "application/vnd.api+json"

  setup :verify_on_exit!

  setup do
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.UserStore)
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)

    for adapter <- [MemberStore, WalletStore, PartnerStore, EnrolmentMailer],
        do: stub_with_adapter(adapter)

    :ok
  end

  setup :sign_in_operator

  describe "POST /api/v1/members" do
    test "[BE_7_3] POST /api/v1/members returns one 422 error per invalid attribute",
         %{conn: conn} do
      conn = post_member(conn, %{"name" => "", "email" => "ada"})

      assert %{"errors" => errors} = json_response(conn, 422, @media_type)

      assert errors |> Enum.map(&{&1["code"], &1["source"]["pointer"]}) |> Enum.sort() == [
               {"invalid_format", "/data/attributes/email"},
               {"required", "/data/attributes/name"}
             ]

      assert Enum.all?(errors, &(&1["status"] == "422" and is_binary(&1["title"])))
    end

    test "[BE_7_3] POST /api/v1/members returns 422, not 500, for a NUL character in the name",
         %{conn: conn} do
      conn = post_member(conn, %{"name" => "Ada\u0000", "email" => "ada.t27@example.com"})

      assert [%{"code" => "invalid_format", "source" => %{"pointer" => "/data/attributes/name"}}] =
               json_response(conn, 422, @media_type)["errors"]
    end

    test "[BE_7_3] POST /api/v1/members treats missing attributes as required", %{conn: conn} do
      conn = post_document(conn, %{"data" => %{"type" => "members"}})

      assert %{"errors" => errors} = json_response(conn, 422, @media_type)
      assert errors |> Enum.map(& &1["code"]) |> Enum.uniq() == ["required"]
    end

    test "[BE_7_3] POST /api/v1/members returns 409 for a type other than members",
         %{conn: conn} do
      conn = post_document(conn, %{"data" => %{"type" => "wallets", "attributes" => %{}}})

      assert %{"errors" => [%{"status" => "409", "code" => "conflict"}]} =
               json_response(conn, 409, @media_type)
    end

    test "[BE_7_3] POST /api/v1/members returns 403 for a client-generated id", %{conn: conn} do
      document = %{
        "data" => %{"type" => "members", "id" => Ecto.UUID.generate(), "attributes" => %{}}
      }

      conn = post_document(conn, document)

      assert %{"errors" => [%{"status" => "403", "code" => "client_generated_id"}]} =
               json_response(conn, 403, @media_type)
    end

    for body <- [~s({"data": []}), ~s([]), ~s({"meta": {}})] do
      test "[BE_7_3] POST /api/v1/members returns 400 for the document #{body}", %{conn: conn} do
        conn =
          conn
          |> put_req_header("content-type", @media_type)
          |> post(~p"/api/v1/members", unquote(body))

        assert %{"errors" => [%{"status" => "400", "code" => "bad_request"}]} =
                 json_response(conn, 400, @media_type)
      end
    end

    test "[BE_7_3] POST /api/v1/members returns 400 for malformed JSON", %{conn: conn} do
      {400, _headers, body} =
        assert_error_sent(400, fn ->
          conn
          |> put_req_header("content-type", @media_type)
          |> post(~p"/api/v1/members", "{")
        end)

      assert %{"errors" => [%{"status" => "400", "code" => "bad_request"}]} = Jason.decode!(body)
    end

    for content_type <- ["application/json", "application/vnd.api+json; charset=utf-8"] do
      test "[BE_7_3] POST /api/v1/members returns 415 for Content-Type #{content_type}",
           %{conn: conn} do
        conn =
          conn
          |> put_req_header("content-type", unquote(content_type))
          |> post(~p"/api/v1/members", Jason.encode!(member_document(%{})))

        assert %{"errors" => [%{"status" => "415", "code" => "unsupported_media_type"}]} =
                 json_response(conn, 415, @media_type)
      end
    end
  end

  describe "GET /api/v1/members" do
    setup %{conn: conn} do
      ids =
        for n <- 1..3 do
          conn = post_member(conn, %{"name" => "Member #{n}", "email" => "m#{n}.t27@example.com"})
          json_response(conn, 201, @media_type)["data"]["id"]
        end

      %{ids: ids}
    end

    test "[BE_7_3] GET /api/v1/members lists members in order with pagination links",
         %{conn: conn, ids: ids} do
      conn = get(conn, ~p"/api/v1/members")

      assert %{"data" => data, "links" => links, "meta" => meta} =
               json_response(conn, 200, @media_type)

      assert Enum.map(data, & &1["id"]) == ids
      assert meta == %{"total" => 3}

      assert links == %{
               "first" => "/api/v1/members?page[number]=1&page[size]=20",
               "prev" => nil,
               "next" => nil,
               "last" => "/api/v1/members?page[number]=1&page[size]=20"
             }
    end

    test "[BE_7_3] GET /api/v1/members returns the requested page", %{conn: conn, ids: ids} do
      conn = get(conn, "/api/v1/members?page[number]=2&page[size]=2")

      assert %{"data" => [%{"id" => id}], "links" => links} =
               json_response(conn, 200, @media_type)

      assert id == List.last(ids)
      assert links["prev"] == "/api/v1/members?page[number]=1&page[size]=2"
      assert links["next"] == nil
      assert links["last"] == "/api/v1/members?page[number]=2&page[size]=2"
    end

    test "[BE_7_3] GET /api/v1/members links to the next page", %{conn: conn} do
      conn = get(conn, "/api/v1/members?page[number]=1&page[size]=2")

      assert json_response(conn, 200, @media_type)["links"]["next"] ==
               "/api/v1/members?page[number]=2&page[size]=2"
    end

    for query <- [
          "page[number]=0",
          "page[size]=101",
          "page[size]=abc",
          "page[number]=1.5",
          "page[cursor]=x",
          "page=1",
          "sort=name"
        ] do
      test "[BE_7_3] GET /api/v1/members returns 400 for #{query}", %{conn: conn} do
        conn = get(conn, "/api/v1/members?" <> unquote(query))

        assert %{"errors" => [%{"status" => "400", "code" => "bad_request"}]} =
                 json_response(conn, 400, @media_type)
      end
    end
  end

  describe "GET /api/v1/members/:id" do
    for id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] GET /api/v1/members/#{id} returns 404 for an unknown member", %{conn: conn} do
        conn = get(conn, "/api/v1/members/" <> unquote(id))

        assert %{"errors" => [%{"status" => "404", "code" => "not_found"}]} =
                 json_response(conn, 404, @media_type)
      end
    end

    test "[BE_7_3] GET /api/v1/members/:id returns 400 for a query parameter", %{conn: conn} do
      conn = get(conn, "/api/v1/members/#{Ecto.UUID.generate()}?include=wallet")

      assert json_response(conn, 400, @media_type)["errors"] |> hd() |> Map.get("code") ==
               "bad_request"
    end
  end

  test "[BE_7_3] returns 406 for an Accept header that admits no JSON format", %{conn: conn} do
    {406, _headers, body} =
      assert_error_sent(406, fn ->
        conn |> put_req_header("accept", "text/html") |> get(~p"/api/v1/members")
      end)

    assert %{"errors" => [%{"status" => "406", "code" => "not_acceptable"}]} = Jason.decode!(body)
  end

  test "[BE_7_3] responses never contain the internal member id", %{conn: conn} do
    created = post_member(conn, %{"name" => "Ada", "email" => "ada.t27@example.com"})
    id = json_response(created, 201, @media_type)["data"]["id"]
    {:ok, %{member: member}} = LoyaltyEngine.Members.fetch_member(Partners.demo_partner_id(), id)

    wallets =
      json_response(get(conn, ~p"/api/v1/members/#{id}/wallets"), 200, @media_type)

    [%{"id" => wallet_id}] = wallets["data"]

    for path <- [
          "/api/v1/members",
          "/api/v1/members/#{id}",
          "/api/v1/members/#{id}/wallets",
          "/api/v1/wallets/#{wallet_id}"
        ] do
      body = get(conn, path).resp_body

      refute body =~ ~s("id":#{member.id})
      refute body =~ ~s("member_id")
    end
  end

  test "[BE_7_3] GET /api/v1/members/:id identifies and includes the member's wallets", %{
    conn: conn
  } do
    created = post_member(conn, %{"name" => "Ada", "email" => "ada.t27@example.com"})
    id = json_response(created, 201, @media_type)["data"]["id"]

    wallets =
      json_response(get(conn, ~p"/api/v1/members/#{id}/wallets"), 200, @media_type)

    [%{"id" => wallet_id}] = wallets["data"]

    for path_id <- [id, String.upcase(id)] do
      document = json_response(get(conn, "/api/v1/members/#{path_id}"), 200, @media_type)

      assert document["data"]["id"] == id

      assert document["data"]["relationships"]["wallets"]["data"] == [
               %{"type" => "wallets", "id" => wallet_id}
             ]

      assert document["included"] == wallets["data"]
    end
  end

  test "[BE_7_3] GET /api/v1/members identifies and includes each member's wallets", %{conn: conn} do
    for n <- 1..2, do: post_member(conn, %{"name" => "M#{n}", "email" => "m#{n}.t27@example.com"})

    document = json_response(get(conn, ~p"/api/v1/members"), 200, @media_type)
    data = document["data"]

    for member <- data do
      wallets =
        json_response(
          get(conn, member["relationships"]["wallets"]["links"]["related"]),
          200,
          @media_type
        )

      assert member["relationships"]["wallets"]["data"] ==
               Enum.map(wallets["data"], &Map.take(&1, ["type", "id"]))
    end

    identified_ids =
      for member <- data, wallet <- member["relationships"]["wallets"]["data"], do: wallet["id"]

    assert Enum.map(document["included"], & &1["id"]) == identified_ids

    assert Enum.all?(
             document["included"],
             &(&1["links"]["self"] == "/api/v1/wallets/#{&1["id"]}")
           )
  end

  test "[BE_7_3] GET /api/v1/members/:id returns the same document as its creation", %{conn: conn} do
    created = conn |> post_member(%{"name" => "Ada", "email" => "ada.t27@example.com"})
    %{"data" => %{"id" => id}} = document = json_response(created, 201, @media_type)

    conn = get(conn, ~p"/api/v1/members/#{id}")

    assert json_response(conn, 200, @media_type) == document
  end

  test "[BE_7_3] POST /api/v1/members returns 422 too_long for a name of 101 code points",
       %{conn: conn} do
    name = String.duplicate("e\u0301", 50) <> "a"

    conn = post_member(conn, %{"name" => name, "email" => "ada.t27@example.com"})

    assert %{"errors" => [%{"code" => "too_long"}]} = json_response(conn, 422, @media_type)

    assert LoyaltyEngine.Members.list_members(Partners.demo_partner_id(), %{})
           |> elem(1)
           |> Map.get(:total) == 0
  end

  test "[BE_7_3] GET /api/v1/members returns 400 for a page whose offset does not fit in a bigint",
       %{conn: conn} do
    conn = get(conn, "/api/v1/members?page[number]=9223372036854775807")

    assert %{"errors" => [%{"status" => "400"}]} = json_response(conn, 400, @media_type)
  end

  for {content_type, status} <- [{"application/json", 415}, {"application/vnd.api+json", 400}] do
    test "[BE_7_3] POST /api/v1/members with a malformed #{content_type} body returns #{status}",
         %{conn: conn} do
      request = fn ->
        conn
        |> put_req_header("content-type", unquote(content_type))
        |> post(~p"/api/v1/members", "{")
      end

      body =
        case unquote(status) do
          415 -> request.().resp_body
          400 -> assert_error_sent(400, request) |> elem(2)
        end

      assert %{"errors" => [%{"status" => status}]} = Jason.decode!(body)
      assert status == Integer.to_string(unquote(status))
    end
  end

  test "[BE_7_3] POST /api/v1/members returns 500 if the new member already has a wallet",
       %{conn: conn} do
    expect(WalletOpenerMock, :open, fn _member_id -> {:error, :wallet_exists} end)

    conn = post_member(conn, %{"name" => "Ada", "email" => "ada.t27@example.com"})

    assert %{"errors" => [%{"status" => "500", "code" => "internal_server_error"}]} =
             json_response(conn, 500, @media_type)
  end

  test "[BE_7_7] POST /api/v1/members enrols a new member with its wallet, without accounts", %{
    conn: conn
  } do
    created =
      post_member(conn, %{
        "customerReference" => "C-1",
        "name" => "Ada Lovelace",
        "email" => "ada.t27@example.com"
      })

    assert %{"data" => data} = json_response(created, 201, @media_type)
    assert %{"type" => "members", "id" => id} = data

    assert data["attributes"] == %{
             "customerReference" => "C-1",
             "name" => "Ada Lovelace",
             "email" => "ada.t27@example.com"
           }

    assert data["links"] == %{"self" => "/api/v1/members/#{id}"}

    assert get_resp_header(created, "location") == ["/api/v1/members/#{id}"]
    assert {:ok, _uuid} = Ecto.UUID.cast(id)

    wallets_conn = get(conn, ~p"/api/v1/members/#{id}/wallets")

    assert %{"data" => [%{"type" => "wallets", "id" => wallet_id}], "meta" => %{"total" => 1}} =
             json_response(wallets_conn, 200, @media_type)

    assert data["relationships"] == %{
             "wallets" => %{
               "data" => [%{"type" => "wallets", "id" => wallet_id}],
               "links" => %{"related" => "/api/v1/members/#{id}/wallets"}
             }
           }

    assert json_response(created, 201, @media_type)["included"] == [
             %{
               "type" => "wallets",
               "id" => wallet_id,
               "relationships" => %{
                 "member" => %{"data" => %{"type" => "members", "id" => id}},
                 "accounts" => %{"data" => []}
               },
               "links" => %{"self" => "/api/v1/wallets/#{wallet_id}"}
             }
           ]
  end

  test "[BE_7_7] POST /api/v1/members returns 422 taken for an email the partner already enrolled",
       %{conn: conn} do
    post_member(conn, %{
      "customerReference" => "C-1",
      "name" => "Ada",
      "email" => "ada.t27@example.com"
    })

    conn =
      post_member(conn, %{
        "customerReference" => "C-2",
        "name" => "Other",
        "email" => "ADA.t27@example.com"
      })

    assert %{"errors" => [error]} = json_response(conn, 422, @media_type)
    assert error["code"] == "taken"
    assert error["source"] == %{"pointer" => "/data/attributes/email"}
  end

  test "[BE_7_7] POST /api/v1/members returns 422 taken for a customer reference already used",
       %{conn: conn} do
    post_member(conn, %{
      "customerReference" => "C-1",
      "name" => "Ada",
      "email" => "ada.t27@example.com"
    })

    conn =
      post_member(conn, %{
        "customerReference" => "C-1",
        "name" => "Grace",
        "email" => "grace.t27@example.com"
      })

    assert %{"errors" => [error]} = json_response(conn, 422, @media_type)
    assert error["code"] == "taken"
    assert error["source"] == %{"pointer" => "/data/attributes/customerReference"}
  end

  test "[BE_7_7] POST /api/v1/members links the member another partner enrolled and emails a notice",
       %{conn: conn} do
    %{member_id: member_id, wallet_id: wallet_id} =
      enrol_member!(%{name: "A. Lovelace", email: "ada.t27@example.com"}, insert_partner!("Acme"))

    assert_email_sent(subject: "Acme enrolled you in its loyalty program")

    conn =
      post_member(conn, %{
        "customerReference" => "C-1",
        "name" => "Ada Lovelace",
        "email" => "ada.t27@example.com"
      })

    assert %{"data" => %{"id" => ^member_id} = data} = json_response(conn, 201, @media_type)
    assert data["attributes"]["name"] == "Ada Lovelace"
    assert data["relationships"]["wallets"]["data"] == [%{"type" => "wallets", "id" => wallet_id}]
    assert_email_sent(subject: "Demo partner enrolled you in its loyalty program")
  end

  test "[BE_7_7] a partner reaches only the members it enrolled", %{conn: conn} do
    %{member_id: other_id} =
      enrol_member!(%{name: "Grace", email: "grace.t27@example.com"}, insert_partner!("Acme"))

    post_member(conn, %{"name" => "Ada", "email" => "ada.t27@example.com"})

    assert %{"data" => [%{"attributes" => %{"name" => "Ada"}}], "meta" => %{"total" => 1}} =
             json_response(get(conn, ~p"/api/v1/members"), 200, @media_type)

    for path <- ["/api/v1/members/#{other_id}", "/api/v1/members/#{other_id}/wallets"] do
      assert %{"errors" => [%{"code" => "not_found"}]} =
               conn |> get(path) |> Map.get(:resp_body) |> Jason.decode!()
    end
  end

  test "[BE_11_1] shows the member's email to a partner that enrolled it in another case", %{
    conn: conn
  } do
    %{member_id: member_id} =
      enrol_member!(%{name: "A. Lovelace", email: "ada.t27@example.com"}, insert_partner!("Acme"))

    created = post_member(conn, %{"name" => "Ada", "email" => "ADA.t27@example.com"})

    for conn <- [created, get(conn, ~p"/api/v1/members/#{member_id}")] do
      assert %{"id" => ^member_id, "attributes" => %{"email" => "ada.t27@example.com"}} =
               Jason.decode!(conn.resp_body)["data"]
    end
  end

  # Every member gets a customer reference unless the test gives one.
  defp post_member(conn, attributes) do
    attributes = Map.put_new(attributes, "customerReference", "C-#{attributes["email"]}")
    post_document(conn, member_document(attributes))
  end

  defp member_document(attributes),
    do: %{"data" => %{"type" => "members", "attributes" => attributes}}

  defp post_document(conn, document) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(~p"/api/v1/members", Jason.encode!(document))
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
