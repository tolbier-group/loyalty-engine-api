defmodule LoyaltyEngine.Webhooks.Adapters.Req.WebhookClientTest do
  # Synchronous: it replaces the Req options that route every other test's
  # requests to a stub, so it posts through Finch to a real socket.
  use ExUnit.Case, async: false

  @moduletag :integration

  alias LoyaltyEngine.Webhooks.Adapters.Req.WebhookClient

  @chunk :binary.copy("x", 64 * 1024)

  setup do
    settings = Application.fetch_env!(:loyalty_engine, LoyaltyEngine.Webhooks)

    Application.put_env(
      :loyalty_engine,
      LoyaltyEngine.Webhooks,
      Keyword.put(settings, :req_options, [])
    )

    on_exit(fn -> Application.put_env(:loyalty_engine, LoyaltyEngine.Webhooks, settings) end)
  end

  test "[BE_11_19] keeps the status of an answer whose body never ends, and stops reading it" do
    port = serve_endless_body(self())

    task =
      Task.async(fn -> WebhookClient.post("http://127.0.0.1:#{port}/hook", :local, [], "{}") end)

    assert {:ok, {:ok, 200}} = Task.yield(task, 5_000) || Task.shutdown(task)
    assert_receive :client_closed, 5_000
  end

  # Answers 200 with a chunked body that never ends, a chunk every 10 ms, and
  # tells the test when the client closes the connection.
  defp serve_endless_body(test) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(listen)
      {:ok, _request} = :gen_tcp.recv(socket, 0)
      :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n")
      stream(socket, test)
    end)

    port
  end

  defp stream(socket, test) do
    chunk = [Integer.to_string(byte_size(@chunk), 16), "\r\n", @chunk, "\r\n"]

    case :gen_tcp.send(socket, chunk) do
      :ok ->
        Process.sleep(10)
        stream(socket, test)

      {:error, _closed} ->
        send(test, :client_closed)
    end
  end
end
