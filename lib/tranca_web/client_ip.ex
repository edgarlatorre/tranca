defmodule TrancaWeb.ClientIP do
  @moduledoc """
  The visitor's IP address, for rate limiting.

  In production every request arrives from Cloudflare's tunnel connector
  (cloudflared), so the TCP peer is always that pod. Cloudflare's edge
  appends the address it saw the visitor connect from to
  `X-Forwarded-For`, so the **rightmost** entry is the real visitor: the
  entries before it are whatever the client sent, and can be forged.

  Reading `X-Forwarded-For` is only safe when the one proxy in front is
  trusted, so it's opt-in: `config :tranca, #{inspect(__MODULE__)},
  trust_x_forwarded_for: true` (set in `config/prod.exs`). Otherwise the
  TCP peer address is used.

  LiveView can only read connection info (`:peer_data`, `:x_headers`, see
  the socket in `TrancaWeb.Endpoint`) in `mount/3`, so LiveViews call
  `from_socket/1` there and keep the result in an assign.
  """

  @spec from_socket(Phoenix.LiveView.Socket.t()) :: String.t() | nil
  def from_socket(socket) do
    resolve(
      Phoenix.LiveView.get_connect_info(socket, :peer_data),
      Phoenix.LiveView.get_connect_info(socket, :x_headers) || []
    )
  end

  @doc """
  The client IP from the peer data (`%{address: tuple}`) and the
  `x-*` request headers (`[{name, value}]`).
  """
  @spec resolve(map() | nil, [{String.t(), String.t()}], boolean()) :: String.t() | nil
  def resolve(peer_data, x_headers, trust_forwarded? \\ trust_forwarded?()) do
    (trust_forwarded? && rightmost_forwarded_for(x_headers)) || peer_address(peer_data)
  end

  defp rightmost_forwarded_for(x_headers) do
    x_headers
    |> Enum.filter(fn {name, _} -> String.downcase(name) == "x-forwarded-for" end)
    |> Enum.flat_map(fn {_, value} -> String.split(value, ",") end)
    |> List.last()
    |> parse()
  end

  defp parse(nil), do: nil

  defp parse(value) do
    case value |> String.trim() |> String.to_charlist() |> :inet.parse_address() do
      {:ok, address} -> address |> :inet.ntoa() |> to_string()
      {:error, _} -> nil
    end
  end

  defp peer_address(%{address: address}), do: address |> :inet.ntoa() |> to_string()
  defp peer_address(_), do: nil

  defp trust_forwarded? do
    Application.get_env(:tranca, __MODULE__, [])[:trust_x_forwarded_for] == true
  end
end
