defmodule LoyaltyEngine.ImportsTest do
  # Accepting a file records it in the audit log, in a transaction.
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Imports
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.ImportRecorderMock

  setup :verify_on_exit!

  setup do
    stub(EntryRecorderMock, :insert_entry, fn _entry -> :ok end)
    :ok
  end

  @partner "00000000-0000-4000-8000-000000000001"
  @user {:user, "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b", "ada@example.com"}

  @customer ~s({"record":"customer","customerReference":"C-1","name":"Ada","email":"ada.t10@example.com"})
  @operation ~s({"record":"operation","customerReference":"C-1","operationId":"op-1","type":"earn","currency":"PRM","amount":50,"externalReference":"order-7"})

  defp accept(lines) when is_list(lines), do: lines |> Enum.join("\n") |> accept()
  defp accept(content), do: accept(content, @user)

  defp accept(content, actor) do
    with {:ok, rows} <- Imports.read_file(content),
         do: Imports.accept_file(@partner, rows, actor)
  end

  # The rows of a file that is accepted.
  defp rows(content) do
    test = self()

    expect(ImportRecorderMock, :insert_import, fn import, rows ->
      send(test, {:rows, rows})
      {:ok, import}
    end)

    assert {:ok, %Import{}} = accept(content)
    assert_received {:rows, rows}
    rows
  end

  defp line_error(line), do: accept([@customer, line])

  defp operation(changes),
    do: @operation |> Jason.decode!() |> Map.merge(changes) |> Jason.encode!()

  test "[BE_10_2] accepts a file as an import with a row per line" do
    expect(ImportRecorderMock, :insert_import, fn import, rows ->
      assert %Import{
               partner_id: @partner,
               status: :processing,
               total_rows: 2,
               acted_by_user_id: "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b",
               acted_by_api_key_id: nil
             } = import

      assert rows == [
               %{
                 line: 1,
                 record: :customer,
                 customer_reference: "C-1",
                 data: %{name: "Ada", email: "ada.t10@example.com"}
               },
               %{
                 line: 2,
                 record: :operation,
                 customer_reference: "C-1",
                 data: %{
                   operation_id: "op-1",
                   type: "earn",
                   currency: "PRM",
                   amount: 50,
                   external_reference: "order-7"
                 }
               }
             ]

      {:ok, import}
    end)

    assert {:ok, %Import{total_rows: 2}} = accept([@customer, @operation])
  end

  test "[BE_10_2] records the API key that uploads a file" do
    key = "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a"

    expect(ImportRecorderMock, :insert_import, fn import, _rows ->
      assert %Import{acted_by_user_id: nil, acted_by_api_key_id: ^key} = import
      {:ok, import}
    end)

    assert {:ok, _import} = accept(@customer, {:api_key, key, "Till"})
  end

  test "[BE_10_2] reads Windows lines and a byte order mark, and skips blank lines, which count" do
    content = "\uFEFF" <> @customer <> "\r\n\r\n" <> @operation <> "\r\n"

    assert [%{line: 1, record: :customer}, %{line: 3, record: :operation}] = rows(content)
  end

  test "[BE_10_2] trims a customer reference and leaves out the optional fields not given" do
    assert [%{customer_reference: "C-1", data: %{name: nil, email: nil}}] =
             rows(~s({"record":"customer","customerReference":" C-1 ","other":1}))
  end

  test "[BE_10_2] leaves a value that breaks a business rule to its row's outcome" do
    assert [%{data: %{email: "ada"}}, %{data: %{amount: -5}}] =
             rows(
               [
                 ~s({"record":"customer","customerReference":"C-1","email":"ada"}),
                 operation(%{"amount" => -5})
               ]
               |> Enum.join("\n")
             )
  end

  test "[BE_10_2] rejects a file without lines" do
    assert accept("") == {:error, :empty_file}
    assert accept("\n \r\n") == {:error, :empty_file}
  end

  test "[BE_10_2] rejects a file over 50,000 lines or 10 MB" do
    assert accept(List.duplicate(@operation, 50_001)) == {:error, :too_many_lines}

    assert accept(String.duplicate(" ", Imports.max_bytes() + 1)) == {:error, :file_too_large}
  end

  test "[BE_10_2] rejects a customer after an operation" do
    assert accept([@customer, @operation, @customer]) ==
             {:error, {:invalid_line, 3, :customer_after_operation}}
  end

  test "[BE_10_2] rejects a line that is not a JSON object" do
    for line <- ["{", "[1]", "7", <<?", 255, ?">>] do
      assert line_error(line) == {:error, {:invalid_line, 2, :invalid_json}}
    end
  end

  test "[BE_10_2] rejects an unknown record" do
    for line <- [~s({}), ~s({"record":"refund"}), ~s({"record":{}})] do
      assert line_error(line) == {:error, {:invalid_line, 2, :unknown_record}}
    end
  end

  test "[BE_10_2] rejects an operation whose field is missing or of another type" do
    for {field, value} <- [
          {"customerReference", nil},
          {"customerReference", " "},
          {"customerReference", "a\0b"},
          {"operationId", nil},
          {"operationId", ""},
          {"operationId", "ñ"},
          {"operationId", "op\n"},
          {"operationId", String.duplicate("x", 201)},
          {"type", "reversal"},
          {"currency", 1},
          {"amount", "50"},
          {"amount", 1.5},
          {"externalReference", 7}
        ] do
      assert line_error(operation(%{field => value})) ==
               {:error, {:invalid_line, 2, {:invalid_field, field}}}
    end
  end

  test "[BE_10_2] rejects a customer whose name or email is not a text" do
    for field <- ["name", "email"] do
      line = Jason.encode!(%{"record" => "customer", "customerReference" => "C-1", field => 1})
      assert line_error(line) == {:error, {:invalid_line, 2, {:invalid_field, field}}}
    end
  end

  # Reads the file in a process that is killed if its heap, which does not
  # count the file itself, goes over 10 MB.
  defp read_in_little_memory(content) do
    test = self()
    words = div(10_000_000, :erlang.system_info(:wordsize))

    {pid, monitor} =
      :erlang.spawn_opt(fn -> send(test, {self(), Imports.read_file(content)}) end, [
        :monitor,
        max_heap_size: %{size: words, kill: true, error_logger: false}
      ])

    receive do
      {^pid, result} -> result
      {:DOWN, ^monitor, _, _, reason} -> flunk("reading the file ended: #{inspect(reason)}")
    end
  end

  test "[BE_10_10] reads millions of blank lines in little memory, and counts them" do
    blank = String.duplicate("\n", 5_000_000) <> String.duplicate(" \r\n", 1_000_000)

    assert read_in_little_memory(blank) == {:error, :empty_file}
    assert {:ok, [%{line: 6_000_001}]} = read_in_little_memory(blank <> @customer)
  end

  test "[BE_10_10] stops reading at the first invalid line, before the lines over the limit" do
    lines = String.duplicate("x\n", 5_000_000)

    assert read_in_little_memory(lines) == {:error, {:invalid_line, 1, :invalid_json}}
  end

  test "[BE_10_10] accepts 50,000 lines, with blank ones besides" do
    content = String.duplicate(@customer <> "\n\n", Imports.max_lines())

    assert {:ok, rows} = Imports.read_file(content)
    assert length(rows) == 50_000
    assert Imports.read_file(content <> @customer) == {:error, :too_many_lines}
  end

  # A customer's line of a number of bytes, filled with a field that is ignored.
  defp line_of(bytes) do
    start = ~s({"record":"customer","customerReference":"C-1","notes":")
    start <> String.duplicate("x", bytes - byte_size(start) - 2) <> ~s("})
  end

  test "[BE_10_15] accepts a line of 10,000 bytes, and rejects a longer one" do
    assert {:ok, [%{line: 1}, %{line: 2}]} =
             Imports.read_file(Enum.join([line_of(10_000), "  " <> line_of(10_000)], "\n"))

    assert line_error(line_of(10_001)) == {:error, {:invalid_line, 2, :line_too_long}}
  end

  test "[BE_10_15] a line as long as the file takes little memory, whatever its JSON" do
    lists = String.duplicate("[],", 3_000_000)

    for line <- [~s({"record":"customer","x":[#{lists}[]]}), lists] do
      assert read_in_little_memory(@customer <> "\n" <> line) ==
               {:error, {:invalid_line, 2, :line_too_long}}
    end
  end

  test "[BE_11_30] records the import that the actor uploads in the audit log, with its rows" do
    id = "6b1f2e3d-4c5a-4b6c-8d7e-9f0a1b2c3d4e"

    expect(ImportRecorderMock, :insert_import, fn import, _rows ->
      {:ok, %{import | public_id: id}}
    end)

    expect(EntryRecorderMock, :insert_entry, fn %Entry{} = entry ->
      assert %Entry{
               action: :import_created,
               actor_type: :user,
               actor_label: "ada@example.com",
               partner_id: @partner,
               subject_type: :import,
               subject_id: ^id,
               details: %{total_rows: 2}
             } = entry

      :ok
    end)

    assert {:ok, %Import{public_id: ^id}} = accept([@customer, @operation])
  end

  test "[BE_11_30] a rejected file records nothing, and a failed entry fails the acceptance" do
    expect(EntryRecorderMock, :insert_entry, 0, fn _entry -> :ok end)
    assert accept("") == {:error, :empty_file}

    expect(ImportRecorderMock, :insert_import, fn import, _rows -> {:ok, import} end)
    expect(EntryRecorderMock, :insert_entry, fn _entry -> raise "the log is unavailable" end)

    assert_raise RuntimeError, "the log is unavailable", fn -> accept(@customer) end
  end
end
