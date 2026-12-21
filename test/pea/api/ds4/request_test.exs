defmodule Pea.API.Ds4.RequestTest do
  @moduledoc """
  End-to-end streaming tests over a loopback socket using `Pea.API.LoopbackServer`
  and captured `ds4-server` responses: requests without authentication headers,
  bearer proxy credentials, thinking signatures, fragmented tool arguments,
  captured usage counts, and context-overflow error bodies.
  """

  use ExUnit.Case, async: true

  alias Pea.{Content, Message, Model}
  alias Pea.API.{Context, Event}
  alias Pea.API.LoopbackServer

  @haiku_fixture "test/fixtures/ds4_messages_haiku.sse"
  @tools_fixture "test/fixtures/ds4_messages_haiku_tools.sse"
  @max_tokens_fixture "test/fixtures/ds4_messages_haiku_max_tokens.sse"
  @bad_json_fixture "test/fixtures/ds4_error_400_bad_json.json"
  @context_length_fixture "test/fixtures/ds4_error_400_context_length.json"

  @external_resource @haiku_fixture
  @external_resource @tools_fixture
  @external_resource @max_tokens_fixture
  @external_resource @bad_json_fixture
  @external_resource @context_length_fixture

  @haiku File.read!(@haiku_fixture)
  @tools File.read!(@tools_fixture)
  @max_tokens File.read!(@max_tokens_fixture)
  @bad_json File.read!(@bad_json_fixture)
  @context_length File.read!(@context_length_fixture)

  @haiku_id "chatcmpl-0ddf56e64afdfc9ebf21e0c3"
  @tools_id "chatcmpl-d135f816f8f7d02d3cd93a27"
  @tool_call_id "toolu_3e31fb87d8fd180a2bee7243b734cd6d"

  setup do
    %{context: Context.new(messages: [Message.user("Write a haiku about recursion.")])}
  end

  defp model(opts \\ []) do
    struct!(%Model{id: "deepseek-v4-flash", provider: Pea.API.Ds4}, opts)
  end

  defp start_stream(context, server, opts \\ []) do
    {model, opts} = Keyword.pop(opts, :model, model())
    opts = Keyword.merge([base_url: server.base_url], opts)

    Pea.API.stream(context, %{model | opts: opts})
  end

  defp drain(ref, acc \\ []) do
    receive do
      {:pea, ^ref, event} ->
        if Event.terminal?(event),
          do: Enum.reverse([event | acc]),
          else: drain(ref, [event | acc])
    after
      2_000 -> flunk("no terminal event within 2s; got #{length(acc)} events")
    end
  end

  describe "the request" do
    test "sends no authentication headers when no credentials are set", %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server)

      assert {:ok, _message} = Pea.API.await(stream, 2_000)
      assert_received {:loopback_request, request}

      refute List.keyfind(request.headers, "authorization", 0)
      refute List.keyfind(request.headers, "x-api-key", 0)
      refute List.keyfind(request.headers, "anthropic-version", 0)
      assert {"accept", "text/event-stream"} = List.keyfind(request.headers, "accept", 0)
    end

    test "a token that is present is sent as a bearer", %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)

      {:ok, stream} =
        start_stream(context, server, credentials: %Pea.API.Ds4.Credentials{token: "proxy-token"})

      assert {:ok, _message} = Pea.API.await(stream, 2_000)
      assert_received {:loopback_request, request}

      assert {"authorization", "Bearer proxy-token"} =
               List.keyfind(request.headers, "authorization", 0)
    end

    test "POSTs to /v1/messages with the alias verbatim", %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server, model: model(id: "deepseek-v4-pro"))

      assert {:ok, _message} = Pea.API.await(stream, 2_000)
      assert_received {:loopback_request, request}

      assert request.method == "POST"
      assert request.path == "/v1/messages"

      body = JSON.decode!(request.body)
      assert body["model"] == "deepseek-v4-pro"
      assert body["stream"] == true
    end
  end

  describe "replaying the text capture" do
    test "produces thinking, then text, then one :message_end", %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server)
      events = drain(stream.ref)

      assert [{:thinking_start, 0} | _rest] = events
      assert {:message_end, :stop, message} = List.last(events)
      assert 1 == Enum.count(events, &Event.terminal?/1)

      deltas = for {:text_delta, 1, delta} <- events, do: delta
      assert IO.iodata_to_binary(deltas) == Message.text(message)
      assert Message.text(message) =~ "calls itself"

      assert [%Content.Thinking{} = thinking, %Content.Text{}] = message.content
      assert thinking.thinking =~ "recursion"
    end

    test "the chatcmpl- id is the thinking signature",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server)

      assert {:ok, message} = Pea.API.await(stream, 2_000)
      assert [%Content.Thinking{signature: signature} | _rest] = message.content

      assert message.request_id == nil
      assert signature == @haiku_id
    end

    test "usage: the prompt counts as cache creation, output comes from message_delta",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server)

      assert {:ok, message} = Pea.API.await(stream, 2_000)

      assert message.usage.input == 0
      assert message.usage.cache_write == 15
      assert message.usage.cache_read == 0
      assert message.usage.output == 125
    end

    test "the message is attributed to the caller's model and this provider",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @haiku)
      {:ok, stream} = start_stream(context, server, model: model(id: "renamed-by-the-caller"))

      assert {:ok, message} = Pea.API.await(stream, 2_000)

      assert message.model == "renamed-by-the-caller"
      assert message.provider == "ds4"
    end
  end

  describe "replaying the tool-use capture" do
    test "assembles thinking and a tool call from fragmented arguments",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @tools)
      {:ok, stream} = start_stream(context, server)
      events = drain(stream.ref)

      assert {:message_end, :tool_use, message} = List.last(events)
      assert [%Content.Thinking{} = thinking, %Content.ToolCall{} = call] = message.content

      assert thinking.thinking =~ "Melbourne"
      assert thinking.signature == @tools_id

      assert call.id == @tool_call_id
      assert call.name == "get_weather"
      assert call.arguments == %{"city" => "Melbourne"}

      deltas = for {:toolcall_delta, 1, delta} <- events, do: delta
      assert length(deltas) > 1
    end
  end

  describe "replaying the max_tokens capture" do
    test "is :max_tokens with the cut thinking kept and an empty text block",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(body: @max_tokens)
      {:ok, stream} = start_stream(context, server)

      assert {:ok, message} = Pea.API.await(stream, 2_000)

      assert message.stop_reason == :max_tokens

      assert [%Content.Thinking{thinking: "We need a ha"}, %Content.Text{text: ""}] =
               message.content

      assert message.usage.output == 4
    end
  end

  describe "failure paths" do
    test "the captured context-length 400 arrives as :context_overflow",
         %{context: context} do
      {:ok, server} = LoopbackServer.start(status: 400, body: @context_length)
      {:ok, stream} = start_stream(context, server)

      assert {:error, error} = Pea.API.await(stream, 2_000)

      assert error.type == :context_overflow
      assert error.status == 400
      assert error.provider_code == "invalid_request_error"
      assert error.detail.n_prompt_tokens == 400_005
      assert error.detail.n_ctx == 131_072
      assert error.request_id == nil
    end

    test "the captured bad-JSON 400 is a plain :http error", %{context: context} do
      {:ok, server} = LoopbackServer.start(status: 400, body: @bad_json)
      {:ok, stream} = start_stream(context, server)

      assert {:error, error} = Pea.API.await(stream, 2_000)

      assert error.type == :http
      assert error.status == 400
      assert error.provider_code == "invalid_request_error"
      assert error.message == "invalid JSON request"
    end

    test "a non-JSON body falls back to a message naming the server", %{context: context} do
      {:ok, server} =
        LoopbackServer.start(
          status: 502,
          body: "<html>Bad Gateway</html>",
          content_type: "text/html"
        )

      {:ok, stream} = start_stream(context, server)

      assert {:error, error} = Pea.API.await(stream, 2_000)

      assert error.status == 502
      assert error.provider_code == nil
      assert error.message =~ "ds4 returned HTTP 502"
    end
  end

  describe "two local providers on one framing, at once" do
    test "concurrent ds4 and local_messages streams stay on their own sockets",
         %{context: context} do
      {:ok, ds4_server} = LoopbackServer.start(body: @tools)
      {:ok, local_server} = LoopbackServer.start(body: @haiku)

      {:ok, ds4} = start_stream(context, ds4_server)

      {:ok, local} =
        Pea.API.stream(
          context,
          Model.new(Pea.API.LocalMessages, "qwen3-8b", base_url: local_server.base_url)
        )

      assert {:ok, ds4_message} = Pea.API.await(ds4, 2_000)
      assert {:ok, local_message} = Pea.API.await(local, 2_000)

      assert ds4_message.provider == "ds4"
      assert ds4_message.stop_reason == :tool_use
      assert local_message.provider == "local_messages"
      assert local_message.stop_reason == :stop
    end
  end
end
