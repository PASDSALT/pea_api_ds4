sse = """
event: message_start
data: {"type":"message_start","message":{"id":"chatcmpl-000000000000000000000001","type":"message","role":"assistant","model":"deepseek-v4-flash","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":12}}}

event: content_block_start
data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

event: content_block_delta
data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"A fold reduces a sequence into one value."}}

event: content_block_stop
data: {"type":"content_block_stop","index":0}

event: message_delta
data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":9}}

event: message_stop
data: {"type":"message_stop"}

"""

{:ok, server} = Pea.API.LoopbackServer.start(body: sse)

model =
  Pea.Model.new(Pea.API.Ds4, "deepseek-v4-flash",
    base_url: server.base_url,
    max_tokens: 128
  )

{:ok, session} = Pea.start_session(system: "Answer in one sentence.", model: model)

try do
  :ok = Pea.send(session, "What is a fold?")

  collect = fn loop, chunks ->
    receive do
      {:pea_session, ^session, {:text_delta, _index, delta}} ->
        loop.(loop, [chunks, delta])

      {:pea_session, ^session, {:message_end, :stop, message}} ->
        {IO.iodata_to_binary(chunks), message}

      {:pea_session, ^session, {:error, error}} ->
        raise "session failed: #{inspect(error)}"
    after
      5_000 -> raise "timed out waiting for message_end"
    end
  end

  {text, message} = collect.(collect, [])
  "A fold reduces a sequence into one value." = text
  "ds4" = message.provider
  "deepseek-v4-flash" = message.model
  12 = message.usage.cache_write
  9 = message.usage.output
  IO.puts(text)
after
  Pea.stop_session(session)
end
