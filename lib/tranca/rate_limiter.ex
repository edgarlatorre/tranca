defmodule Tranca.RateLimiter do
  @moduledoc """
  In-memory sliding-window rate limiter.

  Each key keeps the timestamps of its allowed hits within its window. A
  call to `hit/2` checks a list of rules together: either every rule has
  room and the hit is recorded under every key, or nothing is recorded and
  the caller learns how long to wait. Denied attempts aren't counted, so
  retrying doesn't extend a lockout.

  The state lives in this process: it is per node and reset on restart,
  which is fine for stopping abuse of a small app.
  """

  use GenServer

  @prune_every :timer.minutes(10)

  @typedoc "`{key, limit, window_ms}`: at most `limit` hits per `window_ms` for `key`."
  @type rule :: {term(), pos_integer(), pos_integer()}

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Records a hit under every rule's key if all of them have room.

  Returns `:ok`, or `{:error, retry_after_ms}` (the longest wait among the
  rules that are full).

  Options: `:server` (default `#{inspect(__MODULE__)}`), `:now` (a
  millisecond timestamp, for tests).
  """
  @spec hit([rule()], keyword()) :: :ok | {:error, pos_integer()}
  def hit(rules, opts \\ []) do
    server = Keyword.get(opts, :server, __MODULE__)
    now = Keyword.get_lazy(opts, :now, fn -> System.monotonic_time(:millisecond) end)
    GenServer.call(server, {:hit, rules, now})
  end

  @doc "Forgets every recorded hit."
  def reset(server \\ __MODULE__), do: GenServer.call(server, :reset)

  @impl true
  def init(:ok) do
    Process.send_after(self(), :prune, @prune_every)
    {:ok, %{}}
  end

  @impl true
  def handle_call({:hit, rules, now}, _from, state) do
    # Drop each key's hits that fell out of its window, then find full rules.
    state =
      Enum.reduce(rules, state, fn {key, _limit, window}, acc ->
        Map.put(acc, key, {window, recent(acc, key, now, window)})
      end)

    waits =
      for {key, limit, window} <- rules,
          {_window, hits} = Map.fetch!(state, key),
          length(hits) >= limit do
        # hits is newest first, so the last one is the next to expire.
        List.last(hits) + window - now
      end

    case waits do
      [] ->
        state =
          Enum.reduce(rules, state, fn {key, _limit, window}, acc ->
            {_window, hits} = Map.fetch!(acc, key)
            Map.put(acc, key, {window, [now | hits]})
          end)

        {:reply, :ok, state}

      waits ->
        {:reply, {:error, max(Enum.max(waits), 1)}, state}
    end
  end

  def handle_call(:reset, _from, _state), do: {:reply, :ok, %{}}

  @impl true
  def handle_info(:prune, state) do
    now = System.monotonic_time(:millisecond)

    state =
      for {key, {window, hits}} <- state,
          hits = Enum.filter(hits, &(&1 > now - window)),
          hits != [],
          into: %{},
          do: {key, {window, hits}}

    Process.send_after(self(), :prune, @prune_every)
    {:noreply, state}
  end

  defp recent(state, key, now, window) do
    case Map.get(state, key) do
      nil -> []
      {_window, hits} -> Enum.filter(hits, &(&1 > now - window))
    end
  end
end
