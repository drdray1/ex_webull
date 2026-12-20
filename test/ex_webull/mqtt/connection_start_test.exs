defmodule ExWebull.Mqtt.ConnectionStartTest do
  @moduledoc """
  Exercises `start_link/1` and the client API against a mocked
  `ExWebull.Transport` adapter (which stands in for the giant generated
  `Tortoise311.Connection` module), so no socket is opened.

  Why this module cannot be `async: true`: every test here starts the
  `ExWebull.Mqtt.Connection` GenServer, and `init/1` calls the patched
  `ExWebull.Transport.mqtt_start_link/1` — as do the subscribe and
  unsubscribe `handle_call/3` clauses — *from the GenServer's own
  process*. Private Mimic stubs are only visible to the process that set
  them up, so the patches must be installed globally via
  `setup :set_mimic_global`, and global Mimic requires `async: false`.
  Even the tests whose interesting assertions are pure callbacks
  (add/remove subscriber, session_id) need the patched startup to get a
  running connection, so they stay here too. Mocking the small adapter
  instead of the giant generated module only changes what gets patched,
  not who sees it.

  Callback-level assertions that do not need the global patches live in
  the async `ExWebull.Mqtt.ConnectionTest` instead.
  """
  use ExUnit.Case, async: false
  use Mimic

  alias ExWebull.Mqtt.Connection
  alias ExWebull.Transport

  setup :set_mimic_global

  setup do
    stub(Transport, :mqtt_start_link, fn _opts ->
      {:ok, spawn(fn -> Process.sleep(:infinity) end)}
    end)

    stub(Transport, :mqtt_subscribe, fn _cid, _topic, _opts -> :ok end)
    stub(Transport, :mqtt_unsubscribe, fn _cid, _topic -> :ok end)
    :ok
  end

  defp capture_connect_opts do
    test = self()

    expect(Transport, :mqtt_start_link, fn opts ->
      send(test, {:connect_opts, opts})
      {:ok, spawn(fn -> Process.sleep(:infinity) end)}
    end)
  end

  test "start_link/1 connects with the session id as client id and app key as username" do
    capture_connect_opts()

    {:ok, conn} =
      Connection.start_link(app_key: "ak", session_id: "sess-1", subscribers: [self()])

    assert_receive {:connect_opts, opts}
    assert opts[:client_id] == "sess-1"
    assert opts[:user_name] == "ak"
    assert {Tortoise311.Transport.Tcp, server} = opts[:server]
    assert server[:host] == ~c"data-api.webull.com"
    assert server[:port] == 1883

    assert Connection.session_id(conn) == "sess-1"
    Connection.stop(conn)
  end

  test "start_link/1 generates a session id when none is given" do
    {:ok, conn} = Connection.start_link(app_key: "ak")

    session_id = Connection.session_id(conn)
    assert session_id =~ ~r/^[0-9a-f]{32}$/

    Connection.stop(conn)
  end

  test "start_link/1 honours host, port and an SSL transport" do
    capture_connect_opts()

    {:ok, conn} =
      Connection.start_link(
        app_key: "ak",
        session_id: "sess-ssl",
        host: "mqtt.example.test",
        port: 8883,
        transport: Tortoise311.Transport.SSL
      )

    assert_receive {:connect_opts, opts}
    assert {Tortoise311.Transport.SSL, server} = opts[:server]
    assert server[:host] == ~c"mqtt.example.test"
    assert server[:port] == 8883
    assert server[:verify] == :verify_none

    Connection.stop(conn)
  end

  test "start_link/1 accepts a :name and stops on connect failure" do
    name = :"mqtt_named_#{System.unique_integer([:positive])}"
    {:ok, _conn} = Connection.start_link(app_key: "ak", session_id: "sess-n", name: name)
    assert Connection.session_id(name) == "sess-n"
    Connection.stop(name)

    expect(Transport, :mqtt_start_link, fn _opts -> {:error, :econnrefused} end)
    Process.flag(:trap_exit, true)

    assert {:error, {:mqtt_connect_failed, :econnrefused}} =
             Connection.start_link(app_key: "ak", session_id: "sess-fail")
  end

  test "subscribe_topic/2 and unsubscribe_topic/2 wrap single topics" do
    test = self()

    expect(Transport, :mqtt_subscribe, 2, fn cid, topic, qos: 0 ->
      send(test, {:sub, cid, topic})
      :ok
    end)

    expect(Transport, :mqtt_unsubscribe, fn cid, topic ->
      send(test, {:unsub, cid, topic})
      :ok
    end)

    {:ok, conn} = Connection.start_link(app_key: "ak", session_id: "sess-t")

    assert :ok = Connection.subscribe_topic(conn, "snapshot")
    assert_receive {:sub, "sess-t", "snapshot"}

    assert :ok = Connection.subscribe_topic(conn, ["tick"])
    assert_receive {:sub, "sess-t", "tick"}

    assert :ok = Connection.unsubscribe_topic(conn, "tick")
    assert_receive {:unsub, "sess-t", "tick"}

    Connection.stop(conn)
  end

  test "add_subscriber/2 and remove_subscriber/2 control the fanout" do
    {:ok, conn} = Connection.start_link(app_key: "ak", session_id: "sess-s")

    assert :ok = Connection.add_subscriber(conn)
    assert :ok = Connection.remove_subscriber(conn)

    Connection.stop(conn)
  end
end
