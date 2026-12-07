defmodule Tranca.Accounts.EmailThrottleTest do
  use ExUnit.Case, async: true

  alias Tranca.Accounts.EmailThrottle

  setup do
    server = start_supervised!({Tranca.RateLimiter, name: nil})

    opts = [
      enabled: true,
      server: server,
      now: 0,
      global: {30, 3_600_000},
      per_ip: {5, 900_000},
      per_email: {3, 900_000}
    ]

    %{opts: opts}
  end

  test "allows 3 emails per address, then asks to wait", %{opts: opts} do
    for i <- 1..3, do: assert(EmailThrottle.allow("1.1.1.#{i}", "a@example.com", opts) == :ok)
    assert EmailThrottle.allow("1.1.1.9", "a@example.com", opts) == {:error, 900}
  end

  test "the address is trimmed and lowercased", %{opts: opts} do
    for email <- ["a@example.com", " A@Example.com", "a@EXAMPLE.COM "],
        do: assert(EmailThrottle.allow(nil, email, opts) == :ok)

    assert {:error, _} = EmailThrottle.allow(nil, "a@example.com", opts)
  end

  test "allows 5 emails per IP", %{opts: opts} do
    for i <- 1..5, do: assert(EmailThrottle.allow("1.1.1.1", "#{i}@example.com", opts) == :ok)
    assert {:error, _} = EmailThrottle.allow("1.1.1.1", "6@example.com", opts)
    assert EmailThrottle.allow("2.2.2.2", "6@example.com", opts) == :ok
  end

  test "allows 30 emails per hour in total", %{opts: opts} do
    for i <- 1..30,
        do: assert(EmailThrottle.allow("10.0.0.#{i}", "#{i}@example.com", opts) == :ok)

    assert {:error, 3600} = EmailThrottle.allow("10.0.1.1", "x@example.com", opts)
  end

  test "an unknown IP still counts against the other limits", %{opts: opts} do
    for _ <- 1..3, do: assert(EmailThrottle.allow(nil, "a@example.com", opts) == :ok)
    assert {:error, _} = EmailThrottle.allow(nil, "a@example.com", opts)
  end

  test "disabled: always allowed", %{opts: opts} do
    opts = Keyword.put(opts, :enabled, false)
    for _ <- 1..10, do: assert(EmailThrottle.allow("1.1.1.1", "a@example.com", opts) == :ok)
  end

  test "message/1 rounds up to minutes" do
    assert EmailThrottle.message(1) =~ "1 minute."
    assert EmailThrottle.message(61) =~ "2 minutes."
    assert EmailThrottle.message(900) =~ "15 minutes."
  end
end
