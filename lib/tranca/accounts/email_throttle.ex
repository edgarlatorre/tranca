defmodule Tranca.Accounts.EmailThrottle do
  @moduledoc """
  Limits how often account emails (login links, confirmations, email
  changes) can be requested.

  Every request sends an email through Resend. Without limits, the public
  forms could be scripted to flood someone's inbox, use up the sending
  quota and hurt the sending domain's reputation. Three limits apply
  together:

    * global: many clients together (a botnet)
    * per client IP: one script
    * per recipient address (trimmed, lowercased): flooding one inbox

  Configure with `config :tranca, #{inspect(__MODULE__)}, ...` (see
  `@defaults`); `enabled: false` turns it off (used in tests).
  """

  alias Tranca.RateLimiter

  @defaults [
    enabled: true,
    global: {30, :timer.hours(1)},
    per_ip: {5, :timer.minutes(15)},
    per_email: {3, :timer.minutes(15)}
  ]

  @doc """
  Records an email request from `ip` (a string, or `nil` if unknown) to
  `email`, if allowed.

  Returns `:ok`, or `{:error, retry_after_seconds}`. Options override the
  application config; `:server` and `:now` go to `Tranca.RateLimiter.hit/2`.
  """
  @spec allow(String.t() | nil, String.t(), keyword()) :: :ok | {:error, pos_integer()}
  def allow(ip, email, opts \\ []) do
    config =
      @defaults
      |> Keyword.merge(Application.get_env(:tranca, __MODULE__, []))
      |> Keyword.merge(opts)

    if config[:enabled], do: check(ip, email, config), else: :ok
  end

  defp check(ip, email, config) do
    rules =
      [
        rule(:account_email, config[:global]),
        ip && rule({:account_email_ip, ip}, config[:per_ip]),
        rule({:account_email_to, normalize(email)}, config[:per_email])
      ]
      |> Enum.reject(&is_nil/1)

    case RateLimiter.hit(rules, Keyword.take(config, [:server, :now])) do
      :ok -> :ok
      {:error, ms} -> {:error, div(ms + 999, 1000)}
    end
  end

  defp rule(key, {limit, window}), do: {key, limit, window}

  defp normalize(email) when is_binary(email), do: email |> String.trim() |> String.downcase()
  defp normalize(_), do: ""

  @doc "A message for a user who hit a limit."
  @spec message(pos_integer()) :: String.t()
  def message(retry_after_seconds) do
    minutes = max(div(retry_after_seconds + 59, 60), 1)
    unit = if minutes == 1, do: "minute", else: "minutes"
    "Too many emails were requested. Please try again in #{minutes} #{unit}."
  end
end
