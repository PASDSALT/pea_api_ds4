defmodule Pea.API.Ds4.Credentials do
  @moduledoc """
  Resolves an optional bearer token for a proxy in front of `ds4-server`.

  `resolve/0` returns `{:ok, nil}` when no credentials are configured. Requests without
  credentials omit the `Authorization` header.

  Inspection hides the token value. Read `:token` directly to access it.

      iex> credentials = %Pea.API.Ds4.Credentials{token: "k1"}
      iex> credentials.token
      "k1"

      iex> Pea.API.Ds4.Credentials.resolve()
      {:ok, nil}

  See [How to set up credentials](https://hexdocs.pm/pea/how-to-set-up-credentials.html).
  """

  @behaviour Pea.API.Credentials

  alias Pea.API.Credentials

  @derive {Inspect, only: []}
  @enforce_keys [:token]
  defstruct [:token]

  @type t :: %__MODULE__{token: String.t() | nil}

  @doc """
  Reads credentials from `config :pea, Pea.API.Ds4, credentials:`.

  Returns `{:ok, credentials}` when configured, or `{:ok, nil}` when none are set.
  """
  @impl true
  @spec resolve() :: {:ok, t() | nil} | {:error, Pea.Error.t()}
  def resolve, do: Credentials.resolve(Pea.API.Ds4, false)
end
