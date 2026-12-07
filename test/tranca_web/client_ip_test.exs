defmodule TrancaWeb.ClientIPTest do
  use ExUnit.Case, async: true

  alias TrancaWeb.ClientIP

  @peer %{address: {10, 42, 0, 7}, port: 50_000}

  test "uses the TCP peer when X-Forwarded-For isn't trusted" do
    headers = [{"x-forwarded-for", "203.0.113.5"}]
    assert ClientIP.resolve(@peer, headers, false) == "10.42.0.7"
  end

  test "uses the rightmost X-Forwarded-For entry when trusted" do
    assert ClientIP.resolve(@peer, [{"x-forwarded-for", "203.0.113.5"}], true) == "203.0.113.5"
  end

  test "a forged X-Forwarded-For doesn't choose the IP: Cloudflare appends the real one" do
    headers = [{"x-forwarded-for", "1.2.3.4, 5.6.7.8, 203.0.113.5"}]
    assert ClientIP.resolve(@peer, headers, true) == "203.0.113.5"
  end

  test "handles repeated headers and IPv6" do
    headers = [{"x-forwarded-for", "1.2.3.4"}, {"X-Forwarded-For", " 2001:db8::1 "}]
    assert ClientIP.resolve(@peer, headers, true) == "2001:db8::1"
  end

  test "falls back to the peer when the header is missing or invalid" do
    assert ClientIP.resolve(@peer, [], true) == "10.42.0.7"
    assert ClientIP.resolve(@peer, [{"x-forwarded-for", "nonsense"}], true) == "10.42.0.7"
  end

  test "nil without peer data" do
    assert ClientIP.resolve(nil, [], true) == nil
  end
end
