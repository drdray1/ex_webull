defmodule ExWebull.FIX.Transport do
  @moduledoc """
  Thin pass-through over `:gen_tcp` / `:ssl` for the FIX session.

  Mirrors `ExWebull.Transport`: every function is a pure forward to
  the underlying OTP module with identical arguments, and the module
  exists as a test seam — `ExWebull.FIX.Session` tests stub this small
  module with Mimic instead of opening sockets (see
  `test/test_helper.exs`).

  The connection-options keyword returned by the caller is passed
  through to `send/3` and `close/2` as well, so the real
  implementation can dispatch between `:gen_tcp` and `:ssl` without
  keeping state. The only option consulted today is `:tls`.
  """

  @doc """
  Opens a TCP or TLS connection to `host:port` in active-binary mode.

  Options:

    - `:tls` — use `:ssl.connect/3` instead of `:gen_tcp.connect/3`
      (default `false`).
    - `:connect_timeout` — milliseconds to wait for the connection
      (default 15_000).
  """
  @spec connect(String.t(), :inet.port_number(), keyword()) ::
          {:ok, term()} | {:error, term()}
  def connect(host, port, opts \\ []) do
    timeout = Keyword.get(opts, :connect_timeout, 15_000)
    charlist_host = String.to_charlist(host)

    if Keyword.get(opts, :tls, false) do
      :ssl.connect(charlist_host, port, [:binary, active: true, verify: :verify_none], timeout)
    else
      :gen_tcp.connect(charlist_host, port, [:binary, active: true, nodelay: true], timeout)
    end
  end

  @doc """
  Sends `data` on `socket`. Dispatches on the `:tls` option exactly
  like `connect/3`.
  """
  @spec send(term(), iodata(), keyword()) :: :ok | {:error, term()}
  def send(socket, data, opts \\ []) do
    if Keyword.get(opts, :tls, false) do
      :ssl.send(socket, data)
    else
      :gen_tcp.send(socket, data)
    end
  end

  @doc "Closes `socket`. Dispatches on the `:tls` option like `connect/3`."
  @spec close(term(), keyword()) :: :ok
  def close(socket, opts \\ []) do
    if Keyword.get(opts, :tls, false) do
      _ = :ssl.close(socket)
      :ok
    else
      _ = :gen_tcp.close(socket)
      :ok
    end
  end
end
