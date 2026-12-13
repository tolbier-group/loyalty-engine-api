defmodule LoyaltyEngineApi.ApiDocs.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  test "[BE_6_27] GET /api/docs mounts Scalar once, on its own element", %{conn: conn} do
    page = conn |> get(~p"/api/docs") |> html_response(200)

    assert page =~ "@scalar/api-reference"
    assert page =~ ~s[Scalar.createApiReference("#scalar", {url: "/api/openapi"})]
    refute page =~ ~s(id="api-reference")
  end

  test "[BE_8_6] the internal document describes every documented route, and is not public", %{
    conn: conn
  } do
    document = OpenApiSpex.OpenApi.to_map(LoyaltyEngineApi.ApiSpec.spec())

    documented =
      for {path, operations} <- document["paths"], verb <- Map.keys(operations), do: {verb, path}

    routes =
      for %{verb: verb, path: path} = route <- LoyaltyEngineApi.Router.__routes__(),
          LoyaltyEngineApi.ApiSpec.documented_route?(route),
          do: {Atom.to_string(verb), String.replace(path, ~r/:(\w+)/, "{\\1}")}

    assert Enum.sort(documented) == Enum.sort(routes)

    for path <- ["/dev/api/openapi", "/dev/api/docs"],
        do: assert(conn |> get(path) |> Map.fetch!(:status) == 404)
  end

  describe "the partner's document" do
    setup %{conn: conn} do
      %{document: conn |> get(~p"/api/openapi") |> json_response(200)}
    end

    test "[BE_8_6] holds exactly the operations a partner's API key reaches", %{
      document: document
    } do
      documented =
        for {path, operations} <- document["paths"],
            verb <- Map.keys(operations),
            do: {verb, path}

      reached =
        for %{verb: verb, path: path} = route <- LoyaltyEngineApi.Router.__routes__(),
            LoyaltyEngineApi.PartnerApiSpec.partner_route?(route),
            do: {Atom.to_string(verb), String.replace(path, ~r/:(\w+)/, "{\\1}")}

      assert Enum.sort(documented) == Enum.sort(reached)
      assert {"post", "/api/v1/wallets/{wallet_id}/earn"} in documented
      assert {"get", "/api/v1/webhook-events"} in documented
      assert {"get", "/api/health"} in documented

      for {_verb, path} <- documented do
        refute path =~ ~r{/(operator|me|api-keys|users|sessions|sign-in-links|webhook-endpoint)\b}
      end
    end

    test "[BE_8_6] authenticates with the API key only, without the operators' header", %{
      document: document
    } do
      assert Map.keys(document["components"]["securitySchemes"]) == ["apiKey"]

      for {path, operations} <- document["paths"],
          path != "/api/health",
          {_verb, operation} <- operations do
        assert operation["security"] == [%{"apiKey" => []}]
        names = for parameter <- operation["parameters"] || [], do: parameter["name"]
        refute "X-Partner-Id" in names
        refute "X-CSRF-Token" in names
      end

      schemas = Map.keys(document["components"]["schemas"])
      refute Enum.any?(schemas, &(&1 =~ ~r/AuditEntry|Reconciliation|ApiKey|Token|Session/))
    end

    test "[BE_10_6] describes the webhooks a partner receives, and a guide to them", %{
      document: document
    } do
      assert document["openapi"] == "3.1.0"

      assert Map.keys(document["webhooks"]) ==
               [
                 "import.completed",
                 "transaction.earned",
                 "transaction.redeemed",
                 "transaction.reversed"
               ]

      delivery = document["webhooks"]["transaction.earned"]["post"]
      headers = for parameter <- delivery["parameters"], do: parameter["name"]
      assert headers == ["webhook-id", "webhook-timestamp", "webhook-signature"]

      body = delivery["requestBody"]["content"]["application/json"]["schema"]
      assert body["properties"]["type"]["enum"] == ["transaction.earned"]
      assert Map.has_key?(body["properties"]["data"]["properties"], "entries")
      assert Map.has_key?(delivery["responses"], "2XX")

      ended = document["webhooks"]["import.completed"]["post"]
      body = ended["requestBody"]["content"]["application/json"]["schema"]
      assert body["properties"]["type"]["enum"] == ["import.completed"]
      assert Map.has_key?(body["properties"]["data"]["properties"], "failedRows")

      guide = document["info"]["description"]

      for topic <- ["Verifying", "Answering", "Retries", "Duplicates", "secret", "demo receiver"],
          do: assert(guide =~ topic)
    end

    test "[BE_11_12] states the delivery policy in force, and where to read the limits", %{
      document: document
    } do
      guide = document["info"]["description"]

      assert guide =~ "more than 5 minutes from\nyour clock"
      assert guide =~ "within 10 seconds"

      assert guide =~
               "5 seconds, 5 minutes, 30 minutes, 2 hours, 5 hours, 10 hours, and 10 hours,\n" <>
                 "8 attempts in about 28 hours"

      assert guide =~ "`GET /api/v1/settings` gives the API's limits in force"
      assert Map.has_key?(document["paths"], "/api/v1/settings")

      movement = document["components"]["schemas"]["Movement"]

      assert get_in(movement, ["properties", "data", "properties", "attributes", "properties"])[
               "amount"
             ]["maximum"] == LoyaltyEngine.Ledger.max_amount()
    end
  end

  test "[BE_11_20] GET /api/docs runs only a pinned, integrity-checked Scalar and its own mount",
       %{conn: conn} do
    conn = get(conn, ~p"/api/docs")
    page = html_response(conn, 200)
    [policy] = get_resp_header(conn, "content-security-policy")

    [_, src, integrity] =
      Regex.run(
        ~r{<script src="([^"]+)" integrity="(sha384-[^"]+)" crossorigin="anonymous">},
        page
      )

    assert src =~ ~r{@scalar/api-reference@\d+\.\d+\.\d+/}
    [_, mount] = Regex.run(~r{<script>([^<]+)</script>}, page)
    mount_hash = Base.encode64(:crypto.hash(:sha256, mount))

    assert integrity =~ ~r|^sha384-[A-Za-z0-9+/]{64}$|
    assert policy =~ "script-src #{src} 'sha256-#{mount_hash}';"
    assert policy =~ "default-src 'none'"
    assert policy =~ "frame-ancestors 'none'"
    refute policy =~ "script-src 'unsafe-inline'"
  end

  test "[BE_11_20] the published reference pins the same Scalar, and its policy allows only its mount",
       %{conn: conn} do
    served = conn |> get(~p"/api/docs") |> html_response(200)
    published = File.read!(Path.expand("../../../../../pages/index.html", __DIR__))
    scalar = ~r{<script src="[^"]+" integrity="[^"]+" crossorigin="anonymous"></script>}

    assert Regex.run(scalar, published) == Regex.run(scalar, served)

    [_, policy] =
      Regex.run(~r{<meta http-equiv="Content-Security-Policy" content="([^"]+)">}, published)

    [_, mount] = Regex.run(~r{<script>([^<]+)</script>}, published)

    assert policy =~ "'sha256-#{Base.encode64(:crypto.hash(:sha256, mount))}'"
    assert policy =~ "default-src 'none'"
  end
end
