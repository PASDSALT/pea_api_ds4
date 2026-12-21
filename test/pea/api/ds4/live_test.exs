defmodule Pea.API.Ds4.LiveTest do
  @invocation """
  ./ds4-server --ctx 32768
  """

  @default_base_url "http://127.0.0.1:8000"
  @default_model_id "deepseek-v4-flash"

  @moduledoc """
  Calls a live `ds4-server`.

  Excluded by default and run explicitly:

      mix test --include ds4

  Start the server before running:

      #{String.trim(@invocation)}

  Set `PEA_DS4_BASE_URL` to override `#{@default_base_url}` and `PEA_DS4_MODEL`
  to override `#{@default_model_id}`.

  Verifies end-to-end streaming and usage reporting, tool-call round trips,
  acceptance of an unknown model id, and HTTP 400 `:context_overflow` responses
  against a real server.
  """

  use ExUnit.Case, async: false

  @moduletag :ds4
  @moduletag timeout: 600_000

  alias Pea.{Content, Message}
  alias Pea.API.{Context, ToolDecl}

  # The first prefill on a cold server can be slow.
  @receive_timeout 300_000
  @max_tokens 512

  @weather_tool ToolDecl.new(
                  "get_weather",
                  "Get the current weather for a city.",
                  %{
                    "type" => "object",
                    "properties" => %{"city" => %{"type" => "string"}},
                    "required" => ["city"]
                  }
                )

  setup_all do
    base_url = System.get_env("PEA_DS4_BASE_URL", @default_base_url)
    model_id = System.get_env("PEA_DS4_MODEL", @default_model_id)

    model =
      Pea.Model.new(Pea.API.Ds4, model_id,
        base_url: base_url,
        receive_timeout: @receive_timeout,
        max_tokens: @max_tokens
      )

    context = Context.new(messages: [Message.user("Reply with the single word: ok")])

    case Pea.API.collect(context, model, timeout: @receive_timeout) do
      {:ok, _message} ->
        %{model: model}

      {:error, error} ->
        raise """
        The ds4 suite needs a running ds4-server at #{base_url}.

            #{String.trim(@invocation)}

        #{error.message}
        """
    end
  end

  describe "a generation" do
    test "streams text and reports usage", %{model: model} do
      context = Context.new(messages: [Message.user("Write a haiku about falcons.")])

      assert {:ok, message} = Pea.API.collect(context, model, timeout: @receive_timeout)

      assert message.stop_reason == :stop
      assert Message.text(message) =~ ~r/\S/
      assert message.usage.output > 0
      # Prompt tokens are reported in cache_read and cache_write.
      assert message.usage.cache_read + message.usage.cache_write > 0
      assert message.request_id == nil
    end

    test "a tool call round-trips on the id returned by the server", %{model: model} do
      context =
        Context.new(
          system: "You are concise.",
          tools: [@weather_tool],
          messages: [Message.user("What is the weather in Melbourne? Use the tool.")]
        )

      assert {:ok, message} = Pea.API.collect(context, model, timeout: @receive_timeout)

      assert message.stop_reason == :tool_use
      assert [%Content.ToolCall{} = call] = Message.tool_calls(message)
      assert call.name == "get_weather"
      assert call.id =~ ~r/^[a-zA-Z0-9_-]+$/

      followup =
        Context.new(
          system: "You are concise.",
          tools: [@weather_tool],
          messages: [
            Message.user("What is the weather in Melbourne? Use the tool."),
            message,
            Message.tool_result(call.id, call.name, ~s({"temp_c": 14}))
          ]
        )

      assert {:ok, answer} = Pea.API.collect(followup, model, timeout: @receive_timeout)
      assert Message.text(answer) =~ ~r/14|fourteen/i
    end
  end

  describe "what the server decides" do
    test "accepts an unknown model id against the loaded GGUF",
         %{model: model} do
      # Check that an unknown model id is accepted. Pea sets message.model
      # from the request, so this assertion does not check the response model field.
      unknown = %{model | id: "nobody-serves-this"}
      context = Context.new(messages: [Message.user("Reply with the single word: ok")])

      assert {:ok, message} = Pea.API.collect(context, unknown, timeout: @receive_timeout)
      assert message.model == "nobody-serves-this"
      assert message.stop_reason == :stop
    end
  end

  describe "failure paths" do
    test "a prompt longer than --ctx is a 400 :context_overflow", %{model: model} do
      # Sized to exceed the documented --ctx 32768 test configuration.
      filler = String.duplicate("The quick brown fox jumps over the lazy dog. ", 40_000)
      context = Context.new(messages: [Message.user(filler)])

      assert {:error, error} = Pea.API.collect(context, model, timeout: @receive_timeout)

      assert error.type == :context_overflow
      assert error.status == 400
      assert is_integer(error.detail.n_ctx)
    end
  end
end
