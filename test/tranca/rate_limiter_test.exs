defmodule Tranca.RateLimiterTest do
  use ExUnit.Case, async: true

  alias Tranca.RateLimiter

  setup do
    server = start_supervised!({RateLimiter, name: nil})
    %{server: server}
  end

  defp hit(server, rules, now), do: RateLimiter.hit(rules, server: server, now: now)

  test "allows up to the limit within the window, then reports the wait", %{server: s} do
    rule = [{:k, 2, 1_000}]

    assert hit(s, rule, 0) == :ok
    assert hit(s, rule, 100) == :ok
    # The oldest hit (t=0) leaves the window at t=1000.
    assert hit(s, rule, 400) == {:error, 600}
  end

  test "the window slides: old hits expire", %{server: s} do
    rule = [{:k, 1, 1_000}]

    assert hit(s, rule, 0) == :ok
    assert {:error, _} = hit(s, rule, 999)
    assert hit(s, rule, 1_000) == :ok
  end

  test "denied attempts are not counted", %{server: s} do
    rule = [{:k, 1, 1_000}]

    assert hit(s, rule, 0) == :ok
    for t <- 1..5, do: assert({:error, _} = hit(s, rule, t * 100))
    # Retrying didn't extend the lockout.
    assert hit(s, rule, 1_000) == :ok
  end

  test "rules are all-or-nothing", %{server: s} do
    assert hit(s, [{:a, 1, 1_000}], 0) == :ok

    # :a is full, so :b isn't recorded either...
    assert {:error, _} = hit(s, [{:a, 1, 1_000}, {:b, 1, 1_000}], 10)
    # ...and still has its full allowance.
    assert hit(s, [{:b, 1, 1_000}], 20) == :ok
  end

  test "the error is the longest wait among the full rules", %{server: s} do
    rules = [{:short, 1, 1_000}, {:long, 1, 5_000}]

    assert hit(s, rules, 0) == :ok
    assert hit(s, rules, 500) == {:error, 4_500}
  end

  test "keys are independent", %{server: s} do
    assert hit(s, [{{:ip, "1.1.1.1"}, 1, 1_000}], 0) == :ok
    assert hit(s, [{{:ip, "2.2.2.2"}, 1, 1_000}], 0) == :ok
  end

  test "reset/1 forgets every hit", %{server: s} do
    assert hit(s, [{:k, 1, 1_000}], 0) == :ok
    assert RateLimiter.reset(s) == :ok
    assert hit(s, [{:k, 1, 1_000}], 1) == :ok
  end
end
