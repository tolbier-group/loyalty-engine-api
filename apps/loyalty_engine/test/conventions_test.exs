defmodule LoyaltyEngine.ConventionsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.TestTypes

  test "[BE_3_1] every domain test file declares exactly one test type" do
    assert TestTypes.files_without_one_type(Path.expand(".", __DIR__)) == []
  end

  @tag :tmp_dir
  test "[BE_5_10] rejects a file whose second test module has no type tag", %{tmp_dir: dir} do
    write_test!(dir, "two_test.exs", """
    defmodule FirstTest do
      @moduletag :unit
    end

    defmodule SecondTest do
    end
    """)

    assert TestTypes.files_without_one_type(dir) == ["two_test.exs"]
  end

  @tag :tmp_dir
  test "[BE_5_10] does not count a type tag inside a string", %{tmp_dir: dir} do
    write_test!(dir, "heredoc_test.exs", ~S'''
    defmodule HeredocTest do
      @doc """
      @moduletag :unit
      """
    end
    ''')

    assert TestTypes.files_without_one_type(dir) == ["heredoc_test.exs"]
  end

  @tag :tmp_dir
  test "[BE_5_10] accepts modules with one type each and rejects two types", %{tmp_dir: dir} do
    write_test!(dir, "nested/ok_test.exs", """
    defmodule UnitTest do
      @moduletag :unit
      @moduletag :slow
    end

    defmodule HttpTest do
      @moduletag :http
    end
    """)

    write_test!(dir, "twice_test.exs", """
    defmodule TwiceTest do
      @moduletag :unit
      @moduletag :integration
    end
    """)

    assert TestTypes.files_without_one_type(dir) == ["twice_test.exs"]
  end

  defp write_test!(dir, name, source) do
    path = Path.join(dir, name)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, source)
  end
end
