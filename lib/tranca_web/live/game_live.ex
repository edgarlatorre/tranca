defmodule TrancaWeb.GameLive do
  @moduledoc """
  LiveView for an active Tranca game table.

  Subscribes to the game PubSub topic and re-renders whenever the game
  server broadcasts an update. Players who land here while a game is still
  waiting are automatically joined if a seat is available.
  """

  use TrancaWeb, :live_view

  import TrancaWeb.GameComponents

  alias Tranca.Accounts.Scope
  alias Tranca.Game
  alias Tranca.Game.Card
  alias Tranca.Games

  @impl true
  def mount(%{"id" => game_id}, _session, socket) do
    # The route requires a logged-in user (see the router).
    user_id = Scope.user_key(socket.assigns.current_scope)

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Tranca.PubSub, "game:#{game_id}")
    end

    socket =
      socket
      |> assign(:game_id, game_id)
      |> assign(:user_id, user_id)
      |> assign(:error, nil)
      |> assign(:message, nil)
      |> assign(:selected_card_ids, [])
      |> assign(:show_round_end, false)
      |> assign(:rounds, [])
      |> load_game()
      |> load_rounds()
      |> assign_helpers()

    {:ok, socket}
  end

  @impl true
  def handle_info({:game_updated, game}, socket) do
    socket =
      socket
      |> assign(:game, game)
      |> assign(:current_player, find_player(game, socket.assigns.user_id))
      |> assign_helpers()

    {:noreply, socket}
  end

  def handle_info({:rematch_created, new_game_id}, socket) do
    {:noreply, push_navigate(socket, to: "/games/#{new_game_id}")}
  end

  @impl true
  def handle_event("select_card", %{"card_id" => card_id}, socket) do
    selected =
      if card_id in socket.assigns.selected_card_ids do
        List.delete(socket.assigns.selected_card_ids, card_id)
      else
        [card_id | socket.assigns.selected_card_ids]
      end

    {:noreply, assign(socket, selected_card_ids: selected)}
  end

  def handle_event("draw_deck", _params, socket) do
    case Games.draw_from_deck(socket.assigns.game_id, player_id(socket)) do
      {:ok, _game} -> {:noreply, assign(socket, message: nil)}
      {:error, reason} -> {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  def handle_event("take_discard", _params, socket) do
    case socket.assigns.selected_card_ids do
      [] ->
        {:noreply,
         assign(socket,
           message:
             "To take the discard pile, select cards to meld with its top card, " <>
               "or add it to one of your team's melds."
         )}

      card_ids ->
        take_discard_pile(socket, {:new_meld, card_ids})
    end
  end

  def handle_event("take_discard_to_meld", %{"meld_index" => index}, socket) do
    case Integer.parse(index) do
      {meld_index, ""} -> take_discard_pile(socket, {:add_to_meld, meld_index})
      _ -> {:noreply, assign(socket, message: format_error(:invalid_meld_index))}
    end
  end

  def handle_event("meld_selected", _params, socket) do
    meld_cards(socket, socket.assigns.selected_card_ids)
  end

  def handle_event("place_red_three", _params, socket) do
    case socket.assigns.selected_card_ids do
      [card_id] -> place_red_three_card(socket, card_id)
      _ -> {:noreply, assign(socket, message: "Select a single red 3 to place.")}
    end
  end

  def handle_event("discard_selected", _params, socket) do
    case socket.assigns.selected_card_ids do
      [card_id] -> discard_card(socket, card_id)
      _ -> {:noreply, assign(socket, message: "Select a single card to discard.")}
    end
  end

  def handle_event("add_to_meld", %{"meld_index" => index}, socket) do
    case socket.assigns.selected_card_ids do
      [card_id] -> add_card_to_meld(socket, String.to_integer(index), card_id)
      _ -> {:noreply, assign(socket, message: "Select a single card to add to a meld.")}
    end
  end

  # Sent by the CardDrag hook when hand cards are dropped on a target. It
  # does the same as the matching button: "new_meld" lays the cards down as
  # a new meld (or places a single red 3 on its own), "meld" adds a single
  # card to that meld, and "discard" discards a single card. Drops are ignored when it isn't the player's
  # turn or the payload is malformed.
  def handle_event("drop_card", %{"card_ids" => [_ | _] = card_ids} = params, socket) do
    if socket.assigns.my_turn and Enum.all?(card_ids, &is_binary/1) do
      drop_cards(socket, params["target"], card_ids, params)
    else
      {:noreply, socket}
    end
  end

  def handle_event("drop_card", _params, socket), do: {:noreply, socket}

  def handle_event("score_round", _params, socket) do
    case Games.score_round(socket.assigns.game_id) do
      {:ok, game} ->
        socket =
          socket
          |> assign(:game, game)
          |> assign(:show_round_end, game.status != :finished)
          |> assign(:round_breakdown, Game.round_breakdown(game))
          |> assign_helpers()

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  def handle_event("continue_round", _params, socket) do
    {:noreply, assign(socket, show_round_end: false)}
  end

  def handle_event("rematch", _params, socket) do
    game_id = socket.assigns.game_id
    user_id = socket.assigns.user_id

    with {:ok, game} <- Games.get_game(game_id),
         {:ok, new_record} <- Games.create_game_record(generate_game_code(), game.player_count),
         {:ok, _pid} <- Games.new_game(new_record.game_id, game.player_count),
         {:ok, _game} <- Games.join_game(new_record.game_id, user_id) do
      Phoenix.PubSub.broadcast(
        Tranca.PubSub,
        "game:#{game_id}",
        {:rematch_created, new_record.game_id}
      )

      {:noreply, push_navigate(socket, to: "/games/#{new_record.game_id}")}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not create rematch. Please try again.")}
    end
  end

  defp take_discard_pile(socket, use) do
    case Games.take_discard_pile(socket.assigns.game_id, player_id(socket), use) do
      {:ok, _game} ->
        {:noreply, assign(socket, selected_card_ids: [], message: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_take_discard_error(reason, use))}
    end
  end

  defp generate_game_code do
    bytes = :crypto.strong_rand_bytes(8)

    bytes
    |> Base.encode64()
    |> String.replace(~r/[^a-zA-Z0-9]/, "")
    |> String.slice(0, 6)
    |> String.downcase()
  end

  defp load_game(socket) do
    game_id = socket.assigns.game_id
    user_id = socket.assigns.user_id

    case Games.get_game(game_id) do
      {:ok, game} ->
        game = maybe_join_user(game, game_id, user_id)

        assign(socket,
          game: game,
          current_player: find_player(game, user_id)
        )

      {:error, :game_not_found} ->
        assign(socket, game: nil, error: "Game not found.")
    end
  end

  defp load_rounds(%{assigns: %{game: %{status: :finished}}} = socket) do
    case Games.list_rounds(socket.assigns.game_id) do
      {:ok, rounds} -> assign(socket, rounds: rounds)
      {:error, _} -> assign(socket, rounds: [])
    end
  end

  defp load_rounds(socket), do: assign(socket, rounds: [])

  defp assign_helpers(%{assigns: %{game: nil}} = socket) do
    assign(socket,
      my_turn: false,
      can_draw: false,
      can_act: false,
      can_take_discard: false,
      discard_blocked: false,
      seats: %{},
      turn_player_id: nil,
      turn_status: nil
    )
  end

  defp assign_helpers(socket) do
    game = socket.assigns.game

    socket =
      assign(socket,
        my_turn: my_turn?(socket),
        can_draw: can_draw?(socket),
        can_act: can_act?(socket),
        discard_blocked: discard_blocked?(socket),
        can_take_discard: can_take_discard?(socket),
        seats: seat_positions(game, socket.assigns.current_player),
        turn_player_id: turn_player_id(game)
      )

    assign(socket, :turn_status, turn_status(socket.assigns))
  end

  # Places every player around the table relative to the viewer, who sits
  # at the bottom. Turn order goes clockwise: the next player sits on the
  # left, the partner (4 players) or opponent (2 players) at the top.
  # Spectators see the table from seat 1.
  defp seat_positions(game, current_player) do
    anchor = if current_player, do: current_player.seat, else: 0

    positions =
      case game.player_count do
        2 -> [:bottom, :top]
        4 -> [:bottom, :left, :top, :right]
      end

    Map.new(game.players, fn player ->
      offset = Integer.mod(player.seat - anchor, game.player_count)
      {Enum.at(positions, offset), player}
    end)
  end

  defp turn_player_id(%Game{status: :playing} = game) do
    case Game.current_player(game) do
      nil -> nil
      player -> player.id
    end
  end

  defp turn_player_id(_game), do: nil

  # One-line hint in the centre of the table about whose turn it is and
  # what to do next.
  defp turn_status(assigns) do
    cond do
      assigns.game.status != :playing ->
        nil

      assigns.can_take_discard ->
        "Your turn · draw from the deck, or meld the discard top to take the pile"

      assigns.can_draw ->
        "Your turn · draw from the deck"

      assigns.can_act ->
        "Your turn · meld, then discard to end your turn"

      true ->
        waiting_on(assigns.game, assigns.turn_player_id)
    end
  end

  defp waiting_on(game, turn_player_id) do
    case Enum.find(game.players, &(&1.id == turn_player_id)) do
      nil -> nil
      player -> "Seat #{player.seat + 1} is playing"
    end
  end

  defp maybe_join_user(%Game{status: :waiting} = game, game_id, user_id) do
    if user_id && not seated?(game, user_id) do
      case Games.join_game(game_id, user_id) do
        {:ok, game} -> game
        {:error, _reason} -> game
      end
    else
      game
    end
  end

  defp maybe_join_user(%Game{status: :playing} = game, game_id, user_id) do
    if user_id && not seated?(game, user_id) do
      case Games.get_player_record(game_id, user_id) do
        {:ok, player} ->
          team = String.to_existing_atom(player.team)

          case Games.rejoin_player(game_id, user_id, player.seat, team) do
            {:ok, game} -> game
            {:error, _reason} -> game
          end

        {:error, _reason} ->
          game
      end
    else
      game
    end
  end

  defp maybe_join_user(%Game{} = game, _game_id, _user_id), do: game

  defp seated?(game, user_id) do
    Enum.any?(game.players, &(&1.user_id == user_id))
  end

  defp find_player(game, user_id) do
    Enum.find(game.players, &(&1.user_id == user_id))
  end

  defp player_id(socket) do
    socket.assigns.current_player && socket.assigns.current_player.id
  end

  defp my_turn?(socket) do
    game = socket.assigns.game
    current = Game.current_player(game)
    current && current.id == player_id(socket)
  end

  defp can_draw?(socket) do
    game = socket.assigns.game
    my_turn?(socket) && game.status == :playing && not game.drawn_this_turn
  end

  defp can_take_discard?(socket) do
    !!can_draw?(socket) and socket.assigns.game.discard_pile != [] and
      not discard_blocked?(socket)
  end

  defp drop_cards(socket, "new_meld", [card_id] = card_ids, _params) do
    if red_three_in_hand?(socket, card_id) do
      place_red_three_card(socket, card_id)
    else
      meld_cards(socket, card_ids)
    end
  end

  defp drop_cards(socket, "new_meld", card_ids, _params), do: meld_cards(socket, card_ids)

  defp drop_cards(socket, "discard", [card_id], _params), do: discard_card(socket, card_id)

  defp drop_cards(socket, "discard", _card_ids, _params),
    do: {:noreply, assign(socket, message: "Select a single card to discard.")}

  defp drop_cards(socket, "meld", card_ids, %{"meld_index" => index}) do
    case {parse_meld_index(index), card_ids} do
      {{:ok, index}, [card_id]} ->
        add_card_to_meld(socket, index, card_id)

      {{:ok, _index}, _card_ids} ->
        {:noreply, assign(socket, message: "Select a single card to add to a meld.")}

      {:error, _card_ids} ->
        {:noreply, socket}
    end
  end

  defp drop_cards(socket, _target, _card_ids, _params), do: {:noreply, socket}

  defp red_three_in_hand?(socket, card_id) do
    case socket.assigns.current_player do
      %{hand: hand} -> Enum.any?(hand, &(&1.id == card_id and Card.red_three?(&1)))
      _ -> false
    end
  end

  defp place_red_three_card(socket, card_id) do
    case Games.place_red_three(socket.assigns.game_id, player_id(socket), card_id) do
      {:ok, _game} ->
        {:noreply,
         assign(socket,
           selected_card_ids: List.delete(socket.assigns.selected_card_ids, card_id),
           message: nil
         )}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  defp meld_cards(socket, card_ids) do
    case Games.meld(socket.assigns.game_id, player_id(socket), card_ids) do
      {:ok, _game} ->
        {:noreply, assign(socket, selected_card_ids: [], message: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  defp discard_card(socket, card_id) do
    case Games.discard(socket.assigns.game_id, player_id(socket), card_id) do
      {:ok, _game} ->
        {:noreply, assign(socket, selected_card_ids: [], message: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  defp add_card_to_meld(socket, meld_index, card_id) do
    case Games.add_to_meld(socket.assigns.game_id, player_id(socket), meld_index, card_id) do
      {:ok, _game} ->
        {:noreply,
         assign(socket,
           selected_card_ids: List.delete(socket.assigns.selected_card_ids, card_id),
           message: nil
         )}

      {:error, reason} ->
        {:noreply, assign(socket, message: format_error(reason))}
    end
  end

  defp parse_meld_index(index) when is_integer(index) and index >= 0, do: {:ok, index}

  defp parse_meld_index(index) when is_binary(index) do
    case Integer.parse(index) do
      {index, ""} when index >= 0 -> {:ok, index}
      _ -> :error
    end
  end

  defp parse_meld_index(_index), do: :error

  defp can_act?(socket) do
    game = socket.assigns.game
    my_turn?(socket) && game.status == :playing && game.drawn_this_turn
  end

  defp discard_blocked?(socket) do
    case socket.assigns.game.discard_pile do
      [top | _] -> Card.black_three?(top)
      _ -> false
    end
  end

  defp format_error(:not_your_turn), do: "It's not your turn."
  defp format_error(:already_drew), do: "You already drew this turn."
  defp format_error(:must_draw_first), do: "Draw a card first."
  defp format_error(:card_not_in_hand), do: "Selected card is not in your hand."
  defp format_error(:invalid_meld), do: "Invalid meld."
  defp format_error(:not_a_red_three), do: "Only a red 3 can be placed on its own."

  defp format_error(:same_rank_meld_not_allowed),
    do: "Melds of the same rank are only allowed for aces and 4s. Use a same-suit sequence."

  defp format_error(:discard_blocked_by_black_three),
    do: "Discard pile is blocked by a black three."

  defp format_error(:invalid_meld_index), do: "Invalid meld."
  defp format_error(:empty_discard_pile), do: "The discard pile is empty."
  defp format_error(_reason), do: "Could not perform that action."

  # Explains why the discard pile could not be taken. Meld errors mean the
  # top card can't be used the way the player chose.
  defp format_take_discard_error(:invalid_meld, {:new_meld, _card_ids}) do
    "You can only take the discard pile if its top card makes a valid meld " <>
      "with the selected cards."
  end

  defp format_take_discard_error(:same_rank_meld_not_allowed, {:new_meld, _card_ids}) do
    "You can only take the discard pile if its top card makes a valid meld " <>
      "with the selected cards. " <> format_error(:same_rank_meld_not_allowed)
  end

  defp format_take_discard_error(:invalid_meld, {:add_to_meld, _index}) do
    "The top card of the discard pile doesn't fit that meld."
  end

  defp format_take_discard_error(reason, _use), do: format_error(reason)

  # True when exactly one card is selected and it is a red 3.
  defp selected_red_three?(player, [card_id]) do
    case Enum.find(player.hand, &(&1.id == card_id)) do
      nil -> false
      card -> Card.red_three?(card)
    end
  end

  defp selected_red_three?(_player, _selected_ids), do: false

  # Spectators see Team A as "own" (bottom) and Team B as opponents (top).
  defp own_team(nil), do: :a
  defp own_team(%{team: team}), do: team

  defp opponent_team(player) do
    case own_team(player) do
      :a -> :b
      :b -> :a
    end
  end
end
