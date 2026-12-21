defmodule Pea.API.Ds4.FixturesTest do
  use ExUnit.Case, async: true

  alias Pea.API.Ds4.Errors

  # Real bytes from a `ds4-server` (commit 6289c51, DeepSeek V4 Flash Q4 on a Mac),
  # captured on 2026-09-11 by `mix pea.capture --provider ds4 --model
  # deepseek-v4-flash`, with and without `--tools`. The max_tokens capture is the
  # same request with `"max_tokens": 4`, sent with curl and saved verbatim.
  #
  # Parse captures independently of Pea.API.SSE to check the decoder's assumptions.

  @haiku "test/fixtures/ds4_messages_haiku.sse"
  @tools "test/fixtures/ds4_messages_haiku_tools.sse"
  @max_tokens "test/fixtures/ds4_messages_haiku_max_tokens.sse"

  @all [@haiku, @tools, @max_tokens]

  defp read(path), do: File.read!(Path.expand(path, File.cwd!()))

  defp events(body) do
    body
    |> String.split("\n\n", trim: true)
    |> Enum.map(fn block ->
      block
      |> String.split("\n", trim: true)
      |> Map.new(fn line ->
        [field, value] = String.split(line, ": ", parts: 2)
        {field, value}
      end)
    end)
  end

  defp payloads(body), do: for(event <- events(body), do: JSON.decode!(event["data"]))

  defp by_type(body), do: body |> payloads() |> Map.new(&{&1["type"], &1})

  defp deltas(body, type) do
    for payload <- payloads(body), payload["delta"]["type"] == type, do: payload["delta"]
  end

  defp block_starts(body) do
    for payload <- payloads(body),
        payload["type"] == "content_block_start",
        do: {payload["index"], payload["content_block"]}
  end

  describe "framing" do
    test "an event is a blank-line-terminated block of two `field: value` lines" do
      for path <- @all, block <- String.split(read(path), "\n\n", trim: true) do
        lines = String.split(block, "\n", trim: true)

        assert length(lines) == 2, "#{path}: #{inspect(block)}"
        assert Enum.count(lines, &String.starts_with?(&1, "event: ")) == 1
        assert Enum.count(lines, &String.starts_with?(&1, "data: ")) == 1
      end
    end

    test "the terminator is \\n\\n with no carriage returns, and the body ends on one" do
      for path <- @all do
        refute read(path) =~ "\r"
        assert String.ends_with?(read(path), "\n\n")
      end
    end

    test "the `event:` field and the payload's own `type` agree, and message_stop is last" do
      for path <- @all do
        for event <- events(read(path)) do
          assert event["event"] == JSON.decode!(event["data"])["type"]
        end

        assert List.last(events(read(path)))["event"] == "message_stop"
      end
    end

    test "the JSON is compact" do
      for path <- @all, refute(read(path) =~ ~r/\}[ \t]+\}/), do: :ok
    end
  end

  describe "identity" do
    test "the message id is chatcmpl- over 24 hex, on the Anthropic path too" do
      for path <- @all do
        assert by_type(read(path))["message_start"]["message"]["id"] =~
                 ~r/^chatcmpl-[0-9a-f]{24}$/
      end
    end

    test "the `model` field echoes the alias the request named" do
      for path <- @all do
        assert by_type(read(path))["message_start"]["message"]["model"] == "deepseek-v4-flash"
      end
    end
  end

  describe "usage" do
    test "message_start counts the whole prompt as cache_creation, with input_tokens zero" do
      # These captures report prompt tokens as cache_creation_input_tokens
      # and input_tokens as zero. Pea preserves those counts.
      for {path, prompt} <- [{@haiku, 15}, {@tools, 344}, {@max_tokens, 15}] do
        usage = by_type(read(path))["message_start"]["message"]["usage"]

        assert usage == %{
                 "input_tokens" => 0,
                 "output_tokens" => 0,
                 "cache_read_input_tokens" => 0,
                 "cache_creation_input_tokens" => prompt
               },
               path
      end
    end

    test "message_delta carries output_tokens alone" do
      for {path, output} <- [{@haiku, 125}, {@tools, 56}, {@max_tokens, 4}] do
        assert by_type(read(path))["message_delta"]["usage"] == %{"output_tokens" => output}
      end
    end
  end

  describe "thinking, which is on by default" do
    test "every capture opens with a thinking block at index 0" do
      for path <- @all do
        assert [{0, %{"type" => "thinking", "thinking" => "", "signature" => ""}} | _rest] =
                 block_starts(read(path))
      end
    end

    test "the block closes with a signature_delta carrying the message id" do
      for path <- @all do
        id = by_type(read(path))["message_start"]["message"]["id"]

        assert [%{"signature" => ^id}] = deltas(read(path), "signature_delta")
      end
    end

    test "blocks serialize: index 0 stops before index 1 starts" do
      for path <- @all do
        types = for payload <- payloads(read(path)), do: {payload["type"], payload["index"]}

        stop_0 = Enum.find_index(types, &(&1 == {"content_block_stop", 0}))
        start_1 = Enum.find_index(types, &(&1 == {"content_block_start", 1}))

        assert stop_0 < start_1, path
      end
    end
  end

  describe "the text capture" do
    test "a text block follows the thinking, and the turn ends with end_turn" do
      assert [{0, %{"type" => "thinking"}}, {1, %{"type" => "text", "text" => ""}}] =
               block_starts(read(@haiku))

      assert by_type(read(@haiku))["message_delta"]["delta"]["stop_reason"] == "end_turn"
    end
  end

  describe "the tool-use capture" do
    test "the tool block follows the thinking directly, with no empty text between" do
      assert [{0, %{"type" => "thinking"}}, {1, block}] = block_starts(read(@tools))

      assert block["type"] == "tool_use"
      assert block["name"] == "get_weather"
      assert block["input"] == %{}
    end

    test "the id is Anthropic's prefix over 32 hex, minted by the server" do
      [{1, block}] = Enum.filter(block_starts(read(@tools)), &match?({1, _}, &1))

      assert block["id"] =~ ~r/^toolu_[0-9a-f]{32}$/
      assert block["id"] =~ ~r/^[a-zA-Z0-9_-]+$/
    end

    test "arguments arrive as fragments that are only valid concatenated" do
      fragments = for delta <- deltas(read(@tools), "input_json_delta"), do: delta["partial_json"]

      assert length(fragments) > 1
      refute "" in fragments
      assert Enum.any?(fragments, &match?({:error, _}, JSON.decode(&1)))
      assert JSON.decode!(Enum.join(fragments)) == %{"city" => "Melbourne"}
    end

    test "the turn stops with tool_use" do
      assert by_type(read(@tools))["message_delta"]["delta"]["stop_reason"] == "tool_use"
    end
  end

  describe "the max_tokens capture" do
    test "thinking cut short still closes with a signature, then an empty text block" do
      # This capture contains an empty text block after the truncated thinking block.
      assert [{0, %{"type" => "thinking"}}, {1, %{"type" => "text", "text" => ""}}] =
               block_starts(read(@max_tokens))

      assert deltas(read(@max_tokens), "text_delta") == []
      assert by_type(read(@max_tokens))["message_delta"]["delta"]["stop_reason"] == "max_tokens"
    end
  end

  describe "the error captures" do
    test "a plain error is a bare error object with the one type" do
      body = read("test/fixtures/ds4_error_400_bad_json.json") |> JSON.decode!()

      assert body == %{
               "error" => %{
                 "message" => "invalid JSON request",
                 "type" => "invalid_request_error"
               }
             }

      assert Errors.parse(body["error"]["type"]) == nil
    end

    test "the context-length error is Anthropic's envelope with the two counts" do
      body = read("test/fixtures/ds4_error_400_context_length.json") |> JSON.decode!()

      assert body["type"] == "error"
      assert body["error"]["type"] == "invalid_request_error"
      assert body["error"]["n_prompt_tokens"] == 400_005
      assert body["error"]["n_ctx"] == 131_072
      assert body["error"]["message"] =~ "configured context size is 131072 tokens"
    end

    test "an error body is plain JSON, so the error path must not run the SSE decoder" do
      for name <- ["ds4_error_400_bad_json.json", "ds4_error_400_context_length.json"] do
        body = read("test/fixtures/#{name}")

        assert {:ok, %{"error" => _}} = JSON.decode(body)
        refute body =~ "\n\n"
      end
    end
  end
end
