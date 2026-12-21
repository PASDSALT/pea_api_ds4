defmodule Pea.API.Ds4Test do
  @moduledoc """
  Provider-specific assertions for `Pea.API.Ds4`, alongside the shared conformance suite:
  default base URL and application config precedence, optional credentials, absent
  request-id header, context-overflow classification, and replay of captured streams.
  """

  use ExUnit.Case, async: true

  use Pea.API.Provider.ConformanceTest,
    provider: Pea.API.Ds4,
    captures: [
      "test/fixtures/ds4_messages_haiku.sse",
      "test/fixtures/ds4_messages_haiku_tools.sse",
      "test/fixtures/ds4_messages_haiku_max_tokens.sse"
    ],
    errors: Pea.API.Ds4.Errors,
    credentials_required: false

  alias Pea.API.Ds4
  alias Pea.API.Event
  alias Pea.API.Provider.ConformanceTest
  alias Pea.Model

  doctest Pea.API.Ds4

  @haiku "test/fixtures/ds4_messages_haiku.sse"
  @tools "test/fixtures/ds4_messages_haiku_tools.sse"
  @bad_json "test/fixtures/ds4_error_400_bad_json.json"
  @context_length "test/fixtures/ds4_error_400_context_length.json"
  @no_credentials %Pea.API.Ds4.Credentials{token: nil}

  defp model(opts \\ []) do
    struct!(%Model{id: "deepseek-v4-flash", provider: Ds4}, opts)
  end

  describe "request/3" do
    test "defaults to ds4-server's port (8000)" do
      %{url: url} = Ds4.request(ConformanceTest.conformance_context(), model(), @no_credentials)

      assert url == "http://127.0.0.1:8000/v1/messages"
    end

    test "the application env is read between the model and the default" do
      Application.put_env(:pea, Pea.API.Ds4, base_url: "http://configured:8000")
      on_exit(fn -> Application.delete_env(:pea, Pea.API.Ds4) end)

      assert %{url: "http://configured:8000/v1/messages"} =
               Ds4.request(ConformanceTest.conformance_context(), model(), @no_credentials)

      assert %{url: "http://explicit:8000/v1/messages"} =
               Ds4.request(
                 ConformanceTest.conformance_context(),
                 model(opts: [base_url: "http://explicit:8000"]),
                 @no_credentials
               )
    end
  end

  describe "provenance" do
    test "a model names this module, which is what a call is routed by" do
      assert model().provider == Ds4
    end

    test "it names itself for the entry log" do
      assert Ds4.name() == "ds4"
    end
  end

  describe "credentials" do
    test "are optional" do
      assert {:ok, nil} = Ds4.credentials(model())
    end
  end

  describe "request_id/2" do
    @model Pea.Model.new(Pea.API.Ds4, "deepseek-v4-flash")

    test "reads nothing, since the server sends no such header" do
      headers = [
        {"content-type", "text/event-stream"},
        {"request-id", "req_011CSHo"},
        {"x-generation-id", "gen-123"}
      ]

      assert Ds4.request_id(@model, headers) == nil
      assert Ds4.request_id(@model, []) == nil
    end
  end

  describe "http_error/3" do
    test "the captured plain 400 is an :http error with the one code" do
      error = Ds4.http_error(400, [], File.read!(@bad_json))

      assert error.type == :http
      assert error.status == 400
      assert error.provider_code == "invalid_request_error"
      assert error.message == "invalid JSON request"
      refute Map.has_key?(error.detail, :n_ctx)
    end

    test "the captured context-length 400 is a :context_overflow with the two counts" do
      error = Ds4.http_error(400, [], File.read!(@context_length))

      assert error.type == :context_overflow
      assert error.status == 400
      assert error.provider_code == "invalid_request_error"
      assert error.detail.n_prompt_tokens == 400_005
      assert error.detail.n_ctx == 131_072
      assert error.message =~ "configured context size is 131072"
    end

    test "a non-JSON body falls back to a message naming the server" do
      error = Ds4.http_error(502, [], "<html>Bad Gateway</html>")

      assert error.type == :server_error
      assert error.provider_code == nil
      assert error.message == "ds4 returned HTTP 502"
    end
  end

  describe "the shared translator on ds4's stream" do
    test "the text capture decodes to thinking, text, and usage under cache_write" do
      {events, message} = ConformanceTest.replay(model(), @haiku)

      assert {:message_end, :stop, ^message} = List.last(events)
      assert 1 == Enum.count(events, &Event.terminal?/1)
      assert [%Pea.Content.Thinking{}, %Pea.Content.Text{text: text}] = message.content
      assert text =~ "calls itself"

      assert message.usage.input == 0
      assert message.usage.cache_write == 15
      assert message.usage.output == 125
    end

    test "the chatcmpl- id is the thinking signature" do
      {_events, message} = ConformanceTest.replay(model(), @haiku)

      assert message.request_id == nil

      assert [%Pea.Content.Thinking{signature: "chatcmpl-0ddf56e64afdfc9ebf21e0c3"} | _] =
               message.content
    end

    test "the model id on the message is the caller's, not the wire's" do
      {_events, message} = ConformanceTest.replay(model(id: "renamed-by-the-caller"), @haiku)

      assert message.model == "renamed-by-the-caller"
      assert message.provider == "ds4"
    end

    test "a tool call arrives with its toolu_ id and fragmented arguments" do
      {events, message} = ConformanceTest.replay(model(), @tools)

      assert message.stop_reason == :tool_use
      assert [call] = Pea.Message.tool_calls(message)
      assert call.id == "toolu_3e31fb87d8fd180a2bee7243b734cd6d"
      assert call.arguments == %{"city" => "Melbourne"}

      deltas = for {:toolcall_delta, _index, delta} <- events, do: delta
      assert length(deltas) > 1
    end
  end
end
