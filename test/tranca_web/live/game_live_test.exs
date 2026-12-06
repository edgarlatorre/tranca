defmodule TrancaWeb.GameLiveTest do
  @moduledoc false
  use TrancaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Tranca.Game.Card
  alias Tranca.Game.Meld
  alias Tranca.Games

  describe "GameLive" do
    test "renders the game table for a waiting game", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_waiting_game("waiting-game", 4, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/waiting-game")

      assert has_element?(view, "h1", "Game waiting-game")
      assert has_element?(view, "p", "Waiting for players")
      assert has_element?(view, "p", "2 / 4 players joined")
      assert has_element?(view, "#waiting-hint", "starts automatically")
    end

    test "starts the match for everyone when the second player joins", %{conn: conn} do
      setup_waiting_game("auto-start-game", 2, ["creator"])

      creator_conn = Plug.Test.init_test_session(conn, %{"user_id" => "creator"})
      {:ok, creator_view, _html} = live(creator_conn, ~p"/games/auto-start-game")
      assert has_element?(creator_view, "p", "1 / 2 players joined")

      # The second player opens the game link and takes the last seat.
      joiner_conn = Plug.Test.init_test_session(build_conn(), %{"user_id" => "joiner"})
      {:ok, joiner_view, _html} = live(joiner_conn, ~p"/games/auto-start-game")

      assert {:ok, game} = Games.get_game("auto-start-game")
      assert game.status == :playing
      assert {:ok, record} = Games.get_game_record("auto-start-game")
      assert record.status == "playing"

      for view <- [creator_view, joiner_view] do
        refute has_element?(view, "#waiting-room")
        assert has_element?(view, "#player-hand")
        assert has_element?(view, "#draw-deck")
      end
    end

    test "opening the game again in the same session does not take a second seat", %{
      conn: conn
    } do
      setup_waiting_game("same-session-game", 2, ["creator"])
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "creator"})

      {:ok, _view, _html} = live(conn, ~p"/games/same-session-game")
      {:ok, view, _html} = live(conn, ~p"/games/same-session-game")

      assert has_element?(view, "p", "1 / 2 players joined")
      assert {:ok, game} = Games.get_game("same-session-game")
      assert game.status == :waiting
      assert length(game.players) == 1
    end

    test "auto-joins a waiting game when user is not seated", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "late-joiner"})
      setup_waiting_game("auto-join-game", 4, ["player-1"])

      {:ok, view, _html} = live(conn, ~p"/games/auto-join-game")

      assert has_element?(view, "span", "You")
      assert {:ok, game} = Games.get_game("auto-join-game")
      assert length(game.players) == 2
    end

    test "shows an error for a missing game", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})

      {:ok, view, _html} = live(conn, ~p"/games/missing-game")

      assert has_element?(view, "p", "Game not found")
    end

    test "shows a full game to a user who is not seated", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "spectator"})
      setup_waiting_game("spectated-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/spectated-game")

      assert has_element?(view, "p", "You are not seated at this table")
      refute has_element?(view, "#player-hand")
    end

    test "renders playing game state", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("playing-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/playing-game")

      assert has_element?(view, "p", "Round 1")
      assert has_element?(view, "h3", "Team A")
      assert has_element?(view, "h3", "Team B")
    end

    test "re-renders when the game state is updated", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("pubsub-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/pubsub-game")

      assert has_element?(view, "#draw-deck", "63")

      {:ok, game} = Games.get_game("pubsub-game")

      Phoenix.PubSub.broadcast(
        Tranca.PubSub,
        "game:pubsub-game",
        {:game_updated, %{game | round: 2}}
      )

      assert has_element?(view, "p", "Round 2")
    end

    test "draws a card from the deck", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("draw-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/draw-game")

      assert {:ok, game_before} = Games.get_game("draw-game")
      hand_size = length(Enum.find(game_before.players, &(&1.user_id == "player-1")).hand)

      assert view |> element("#draw-deck") |> render_click()

      assert {:ok, game_after} = Games.get_game("draw-game")
      player = Enum.find(game_after.players, &(&1.user_id == "player-1"))
      assert length(player.hand) == hand_size + 1
      assert game_after.drawn_this_turn
    end

    test "discards a selected card", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("discard-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.draw_from_deck("discard-game", "player-0")
      current_player = Enum.at(game.players, game.turn)
      card_to_discard = hd(current_player.hand)

      {:ok, view, _html} = live(conn, ~p"/games/discard-game")

      view
      |> element("button[phx-value-card_id='#{card_to_discard.id}']")
      |> render_click()

      view
      |> element("#discard-selected")
      |> render_click()

      assert {:ok, updated_game} = Games.get_game("discard-game")
      assert updated_game.turn == 1
      assert hd(updated_game.discard_pile).id == card_to_discard.id
    end

    test "melds selected cards", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("meld-game", 2, ["player-1", "player-2"])

      meld_cards = [
        Card.new("meld-1", :ace, :hearts, 20),
        Card.new("meld-2", :ace, :diamonds, 20),
        Card.new("meld-3", :ace, :spades, 20),
        Card.new("meld-4", :ace, :clubs, 20)
      ]

      prepare_player_hand(
        "meld-game",
        "player-0",
        meld_cards ++ [Card.new("extra", :two, :hearts, 20)]
      )

      {:ok, _game} = Games.draw_from_deck("meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/meld-game")

      for card <- meld_cards do
        view
        |> element("button[phx-value-card_id='#{card.id}']")
        |> render_click()
      end

      view
      |> element("#meld-selected")
      |> render_click()

      assert {:ok, game} = Games.get_game("meld-game")
      assert length(game.teams.a.melds) == 1
    end

    test "adds a selected card to an existing meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("add-game", 2, ["player-1", "player-2"])

      base_meld =
        Meld.new([
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5),
          Card.new("four-3", :four, :spades, 5)
        ])

      extra = Card.new("four-4", :four, :clubs, 5)

      {:ok, pid} = Tranca.Games.Supervisor.lookup("add-game")

      :sys.replace_state(pid, fn state ->
        game = state.game

        game =
          game
          |> put_in([Access.key(:teams), :a, Access.key(:melds)], [base_meld])
          |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
          |> update_player_hand("player-0", [extra])
          |> Map.put(:drawn_this_turn, true)

        %{state | game: game}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/add-game")

      view
      |> element("button[phx-value-card_id='#{extra.id}']")
      |> render_click()

      view
      |> element("button", "Add selected card")
      |> render_click()

      assert {:ok, game} = Games.get_game("add-game")
      assert length(hd(game.teams.a.melds).cards) == 4
    end

    test "takes the discard pile by melding its top card with selected cards", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("take-discard-game", 2, ["player-1", "player-2"])

      top = Card.new("pile-top", :seven, :hearts, 5)
      below = Card.new("pile-below", :king, :clubs, 10)
      h5 = Card.new("h5", :five, :hearts, 5)
      h6 = Card.new("h6", :six, :hearts, 5)
      put_discard_pile("take-discard-game", [top, below])
      prepare_player_hand("take-discard-game", "player-0", [h5, h6])

      {:ok, view, _html} = live(conn, ~p"/games/take-discard-game")

      assert has_element?(view, "#turn-status", "meld the discard top")

      view |> element("button[phx-value-card_id='h5']") |> render_click()
      view |> element("button[phx-value-card_id='h6']") |> render_click()
      view |> element("#take-discard") |> render_click()

      assert {:ok, game} = Games.get_game("take-discard-game")
      player = Enum.find(game.players, &(&1.user_id == "player-1"))
      assert player.hand == [below]
      assert game.discard_pile == []
      assert game.drawn_this_turn
      assert [meld] = game.teams.a.melds
      assert top in meld.cards

      assert has_element?(view, "#own-melds-meld-0 #table-card-pile-top")
      refute has_element?(view, "#table-message")
    end

    test "takes the discard pile by adding its top card to a team meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("take-discard-meld-game", 2, ["player-1", "player-2"])

      top = Card.new("pile-top", :seven, :hearts, 5)
      below = Card.new("pile-below", :king, :clubs, 10)

      meld =
        Meld.new([
          Card.new("m4", :four, :hearts, 5),
          Card.new("m5", :five, :hearts, 5),
          Card.new("m6", :six, :hearts, 5)
        ])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("take-discard-meld-game")

      :sys.replace_state(pid, fn state ->
        state = put_in(state.game.teams.a.melds, [meld])
        %{state | game: %{state.game | discard_pile: [top, below]}}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/take-discard-meld-game")

      view |> element("#own-melds-add-discard-top-0") |> render_click()

      assert {:ok, game} = Games.get_game("take-discard-meld-game")
      assert [meld] = game.teams.a.melds
      assert length(meld.cards) == 4
      assert top in meld.cards
      assert below in Enum.find(game.players, &(&1.user_id == "player-1")).hand
      assert game.discard_pile == []
      refute has_element?(view, "#own-melds-add-discard-top-0")
    end

    test "explains how to take the discard pile when no cards are selected", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("take-discard-empty-game", 2, ["player-1", "player-2"])

      put_discard_pile("take-discard-empty-game", [Card.new("pile-top", :seven, :hearts, 5)])

      {:ok, view, _html} = live(conn, ~p"/games/take-discard-empty-game")

      view |> element("#take-discard") |> render_click()

      assert has_element?(view, "#table-message", "select cards to meld with its top card")
      assert {:ok, game} = Games.get_game("take-discard-empty-game")
      refute game.drawn_this_turn
      assert length(game.discard_pile) == 1
    end

    test "rejects taking the discard pile when the top card makes no meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("take-discard-invalid-game", 2, ["player-1", "player-2"])

      top = Card.new("pile-top", :seven, :hearts, 5)
      put_discard_pile("take-discard-invalid-game", [top])

      prepare_player_hand("take-discard-invalid-game", "player-0", [
        Card.new("k1", :king, :clubs, 10),
        Card.new("q1", :queen, :diamonds, 10)
      ])

      {:ok, view, _html} = live(conn, ~p"/games/take-discard-invalid-game")

      view |> element("button[phx-value-card_id='k1']") |> render_click()
      view |> element("button[phx-value-card_id='q1']") |> render_click()
      view |> element("#take-discard") |> render_click()

      assert has_element?(view, "#table-message", "only take the discard pile")
      assert {:ok, game} = Games.get_game("take-discard-invalid-game")
      refute game.drawn_this_turn
      assert game.discard_pile == [top]
      assert game.teams.a.melds == []
    end

    test "shows an error when melding invalid cards", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("invalid-meld-game", 2, ["player-1", "player-2"])

      invalid_cards = [
        Card.new("invalid-1", :ace, :hearts, 20),
        Card.new("invalid-2", :four, :diamonds, 5),
        Card.new("invalid-3", :king, :spades, 10)
      ]

      prepare_player_hand("invalid-meld-game", "player-0", invalid_cards)
      {:ok, _game} = Games.draw_from_deck("invalid-meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/invalid-meld-game")

      for card <- invalid_cards do
        view
        |> element("button[phx-value-card_id='#{card.id}']")
        |> render_click()
      end

      html =
        view
        |> element("#meld-selected")
        |> render_click()

      assert html =~ "Invalid meld"
    end

    test "explains that same-rank melds are only for aces and 4s", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("king-set-game", 2, ["player-1", "player-2"])

      kings = [
        Card.new("king-1", :king, :hearts, 10),
        Card.new("king-2", :king, :diamonds, 10),
        Card.new("king-3", :king, :spades, 10)
      ]

      prepare_player_hand("king-set-game", "player-0", kings)
      {:ok, _game} = Games.draw_from_deck("king-set-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/king-set-game")

      for card <- kings do
        view
        |> element("button[phx-value-card_id='#{card.id}']")
        |> render_click()
      end

      html =
        view
        |> element("#meld-selected")
        |> render_click()

      assert html =~ "only allowed for aces and 4s"
    end

    test "places a selected red 3 in the team's meld area", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("red-three-game", 2, ["player-1", "player-2"])

      red_three = Card.new("red-three", :three, :diamonds, 5)
      ace = Card.new("plain-ace", :ace, :spades, 15)

      prepare_player_hand("red-three-game", "player-0", [red_three, ace])
      {:ok, _game} = Games.draw_from_deck("red-three-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/red-three-game")

      view |> element("button[phx-value-card_id='plain-ace']") |> render_click()
      refute has_element?(view, "#place-red-three")
      view |> element("button[phx-value-card_id='plain-ace']") |> render_click()

      view |> element("button[phx-value-card_id='red-three']") |> render_click()
      view |> element("#place-red-three") |> render_click()

      assert has_element?(view, "#own-melds-red-threes #red-three-red-three")
      refute has_element?(view, "#player-hand button[phx-value-card_id='red-three']")

      {:ok, game} = Games.get_game("red-three-game")
      assert game.teams.a.red_threes == [red_three]
    end

    test "disables action buttons for the non-current player", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-2"})
      setup_playing_game("waiting-turn-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/waiting-turn-game")

      assert has_element?(view, "#meld-selected[disabled]")
      assert has_element?(view, "#discard-selected[disabled]")
      assert has_element?(view, "#take-discard[disabled]")
    end

    test "shows morto indicator when morto is available", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("morto-available-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/morto-available-game")

      assert has_element?(view, "#morto-pile-0")
      assert has_element?(view, "#morto-pile-1")
      refute has_element?(view, "#morto-indicator", "Taken")
    end

    test "picks up morto automatically when player goes out with a canastra", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("morto-pickup-game", 2, ["player-1", "player-2"])

      last_card = Card.new("last-card", :four, :hearts, 5)

      limpa =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("limpa-#{i}", :four, suit, 5)
          end
        )

      {:ok, pid} = Tranca.Games.Supervisor.lookup("morto-pickup-game")

      :sys.replace_state(pid, fn state ->
        game = state.game

        game =
          game
          |> put_in([Access.key(:teams), :a, Access.key(:melds)], [limpa])
          |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
          |> update_player_hand("player-0", [last_card])
          |> Map.put(:drawn_this_turn, true)

        %{state | game: game}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/morto-pickup-game")

      view
      |> element("button[phx-value-card_id='#{last_card.id}']")
      |> render_click()

      view
      |> element("#discard-selected")
      |> render_click()

      assert has_element?(view, "#morto-taken-a", "Team A")
      assert has_element?(view, "#morto-pile-0")
      refute has_element?(view, "#morto-pile-1")

      assert {:ok, game} = Games.get_game("morto-pickup-game")
      assert length(game.mortos) == 1
      assert game.mortos_taken_by == [:a]
    end

    test "shows an empty morto spot and both teams when both are taken", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("morto-taken-game", 2, ["player-1", "player-2"])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("morto-taken-game")

      :sys.replace_state(pid, fn state ->
        %{state | game: %{state.game | mortos: [], mortos_taken_by: [:a, :b]}}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/morto-taken-game")

      refute has_element?(view, "#morto-indicator .card-back")
      assert has_element?(view, "#morto-taken-a", "Team A")
      assert has_element?(view, "#morto-taken-b", "Team B")
    end

    test "offers no way to take a joker back out of a meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("joker-stays-game", 2, ["player-1", "player-2"])

      joker = Card.new("joker", :joker, nil, 50)
      natural = Card.new("natural", :four, :hearts, 5)

      meld =
        Meld.new([
          Card.new("four-1", :four, :diamonds, 5),
          Card.new("four-2", :four, :spades, 5),
          joker
        ])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("joker-stays-game")

      :sys.replace_state(pid, fn state ->
        game =
          state.game
          |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
          |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
          |> update_player_hand("player-0", [natural])
          |> Map.put(:drawn_this_turn, true)

        %{state | game: game}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/joker-stays-game")

      view
      |> element("button[phx-value-card_id='#{natural.id}']")
      |> render_click()

      refute has_element?(view, "#own-melds button", "Replace joker")

      view
      |> element("#own-melds-add-to-meld-0")
      |> render_click()

      assert {:ok, game} = Games.get_game("joker-stays-game")
      [updated_meld] = game.teams.a.melds
      assert Enum.any?(updated_meld.cards, &(&1.id == joker.id))
      assert Enum.any?(updated_meld.cards, &(&1.id == natural.id))
    end

    test "shows black three discard block message", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("black-three-game", 2, ["player-1", "player-2"])

      black_three = Card.new("black-three", :three, :spades, 5)

      {:ok, pid} = Tranca.Games.Supervisor.lookup("black-three-game")

      :sys.replace_state(pid, fn state ->
        %{state | game: %{state.game | discard_pile: [black_three]}}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/black-three-game")

      assert has_element?(view, "#black-three-block", "blocked by a black three")
      assert has_element?(view, "#take-discard[disabled]")
    end

    test "shows round end screen with breakdown", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("round-end-game", 2, ["player-1", "player-2"])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("round-end-game")

      :sys.replace_state(pid, fn state ->
        game = state.game

        limpa =
          Meld.new(
            for {suit, i} <-
                  Enum.with_index([
                    :hearts,
                    :diamonds,
                    :spades,
                    :clubs,
                    :hearts,
                    :diamonds,
                    :spades
                  ]) do
              Card.new("limpa-#{i}", :four, suit, 5)
            end
          )

        game =
          game
          |> put_in([Access.key(:teams), :a, Access.key(:melds)], [limpa])
          |> update_player_hand("player-0", [])
          |> update_player_hand("player-1", [])

        %{state | game: game}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/round-end-game")

      view
      |> element("#score-round")
      |> render_click()

      assert has_element?(view, "#round-end", "Round 1 Complete")
      assert has_element?(view, "#round-end", "Meld points")
      assert has_element?(view, "#round-end", "Canastra bonus")
    end

    test "shows game over screen with scores and round history", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("game-over-game", 2, ["player-1", "player-2"])
      {:ok, _} = Games.save_round_result("game-over-game", 1, 1500, 800, "a")

      {:ok, pid} = Tranca.Games.Supervisor.lookup("game-over-game")

      :sys.replace_state(pid, fn state ->
        game = state.game

        %{
          state
          | game: %{
              game
              | status: :finished,
                winner: :a,
                teams: %{a: %{game.teams.a | score: 1500}, b: %{game.teams.b | score: 800}}
            }
        }
      end)

      {:ok, view, _html} = live(conn, ~p"/games/game-over-game")

      assert has_element?(view, "#game-over", "Team A wins!")
      assert has_element?(view, "#game-over", "1500")
      assert has_element?(view, "#game-over", "800")
      assert has_element?(view, "#game-over", "Round History")
      assert has_element?(view, "#game-over", "Round 1")
    end

    test "creates a rematch and redirects", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("rematch-game", 2, ["player-1", "player-2"])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("rematch-game")

      :sys.replace_state(pid, fn state ->
        game = state.game
        %{state | game: %{game | status: :finished, winner: :a}}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/rematch-game")

      assert {:error, {:live_redirect, %{to: "/games/" <> new_game_id}}} =
               render_click(view, "rematch")

      assert String.length(new_game_id) == 6
      assert {:ok, game} = Games.get_game(new_game_id)
      assert game.player_count == 2
    end

    test "redirects when a rematch is broadcast via PubSub", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-2"})
      setup_playing_game("rematch-pubsub-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/rematch-pubsub-game")

      Phoenix.PubSub.broadcast(
        Tranca.PubSub,
        "game:rematch-pubsub-game",
        {:rematch_created, "rematch-new"}
      )

      assert_redirect(view, "/games/rematch-new")
    end

    test "rejoins a player on refresh during an active game", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("rejoin-game", 2, ["player-1", "player-2"])

      {:ok, pid} = Tranca.Games.Supervisor.lookup("rejoin-game")

      :sys.replace_state(pid, fn state ->
        [player_0] = Enum.filter(state.game.players, &(&1.user_id == "player-2"))
        %{state | game: %{state.game | players: [player_0]}}
      end)

      {:ok, view, _html} = live(conn, ~p"/games/rejoin-game")

      assert has_element?(view, "span", "You")

      assert {:ok, game} = Games.get_game("rejoin-game")
      assert length(game.players) == 2
      assert Enum.any?(game.players, &(&1.user_id == "player-1"))
    end

    test "shows the opponent's melds on top and the player's own team at the bottom", %{
      conn: conn
    } do
      setup_playing_game("meld-sides-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.get_game("meld-sides-game")

      for user_id <- ["player-1", "player-2"] do
        player = Enum.find(game.players, &(&1.user_id == user_id))
        own = player.team |> to_string() |> String.upcase()
        other = if player.team == :a, do: "B", else: "A"

        conn = Plug.Test.init_test_session(conn, %{"user_id" => user_id})
        {:ok, view, _html} = live(conn, ~p"/games/meld-sides-game")

        assert has_element?(view, "#own-melds", "Team #{own}")
        assert has_element?(view, "#opponent-melds", "Team #{other}")
      end
    end

    test "renders responsive layout for mobile", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("responsive-game", 2, ["player-1", "player-2"])

      {:ok, view, html} = live(conn, ~p"/games/responsive-game")

      # The hand and the action bar wrap onto multiple rows instead of
      # scrolling horizontally, and actions keep 44px touch targets.
      assert has_element?(view, "#player-hand.flex-wrap")
      assert has_element?(view, "#table-actions.flex-wrap")
      refute html =~ "overflow-x-auto"
      assert html =~ "min-h-[2.75rem]"
    end

    test "seats players around the table relative to the viewer", %{conn: conn} do
      setup_playing_game("seating-game", 4, ["p1", "p2", "p3", "p4"])
      {:ok, game} = Games.get_game("seating-game")
      me = Enum.find(game.players, &(&1.user_id == "p2"))
      seat_at = fn offset -> rem(me.seat + offset, 4) end

      conn = Plug.Test.init_test_session(conn, %{"user_id" => "p2"})
      {:ok, view, _html} = live(conn, ~p"/games/seating-game")

      # You sit at the bottom (your hand), the next player on the left,
      # your partner at the top and the last player on the right.
      refute has_element?(view, "#seat-#{me.seat}")
      assert has_element?(view, "#your-seat #player-hand")
      assert has_element?(view, "#seat-#{seat_at.(1)}[data-position='left']")
      assert has_element?(view, "#seat-#{seat_at.(2)}[data-position='top']")
      assert has_element?(view, "#seat-#{seat_at.(3)}[data-position='right']")
    end

    test "seats the opponent at the top in a 2-player game", %{conn: conn} do
      setup_playing_game("seating-2p-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.get_game("seating-2p-game")
      opponent = Enum.find(game.players, &(&1.user_id == "player-2"))

      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      {:ok, view, _html} = live(conn, ~p"/games/seating-2p-game")

      assert has_element?(view, "#seat-#{opponent.seat}[data-position='top']")
      refute has_element?(view, "[data-position='left']")
      refute has_element?(view, "[data-position='right']")
    end

    test "shows whose turn it is in the centre of the table", %{conn: conn} do
      setup_playing_game("turn-status-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.get_game("turn-status-game")
      current = Tranca.Game.current_player(game)
      waiting = Enum.find(game.players, &(&1.id != current.id))

      conn = Plug.Test.init_test_session(conn, %{"user_id" => current.user_id})
      {:ok, view, _html} = live(conn, ~p"/games/turn-status-game")
      assert has_element?(view, "#turn-status", "Your turn")

      conn = Plug.Test.init_test_session(build_conn(), %{"user_id" => waiting.user_id})
      {:ok, view, _html} = live(conn, ~p"/games/turn-status-game")
      assert has_element?(view, "#turn-status", "Seat #{current.seat + 1} is playing")
      assert has_element?(view, "#seat-#{current.seat}[data-position='top']")
    end
  end

  describe "drag and drop" do
    test "marks the hand as draggable and the drop targets on the player's turn", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drag-markup-game", 2, ["player-1", "player-2"])
      put_team_melds("drag-markup-game", :a, [four_meld()])
      put_team_melds("drag-markup-game", :b, [four_meld("b")])

      {:ok, view, _html} = live(conn, ~p"/games/drag-markup-game")

      assert has_element?(view, "#player-hand[phx-hook][data-drag='true']")
      assert has_element?(view, "#player-hand [data-card-id]")
      assert has_element?(view, "#take-discard[data-drop='discard']")
      assert has_element?(view, "#own-melds-meld-0[data-drop='meld'][data-meld-index='0']")
      assert has_element?(view, "#own-melds[data-drop='new_meld']")
      assert has_element?(view, "#own-melds-new-meld-slot")
      refute has_element?(view, "#opponent-melds[data-drop]")
      refute has_element?(view, "#opponent-melds [data-drop]")
      refute has_element?(view, "#opponent-melds-new-meld-slot")
    end

    test "marks selected hand cards so a drag carries them all", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      {:ok, game} = setup_playing_game("drag-selected-game", 2, ["player-1", "player-2"])
      [card, other | _] = Enum.at(game.players, 0).hand

      {:ok, view, _html} = live(conn, ~p"/games/drag-selected-game")

      view |> element("#hand-card-#{card.id}") |> render_click()

      assert has_element?(view, "#hand-card-#{card.id}[data-selected]")
      refute has_element?(view, "#hand-card-#{other.id}[data-selected]")
    end

    test "dropping selected cards on the team's meld area lays down a new meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-new-meld-game", 2, ["player-1", "player-2"])

      aces = [
        Card.new("ace-1", :ace, :hearts, 20),
        Card.new("ace-2", :ace, :diamonds, 20),
        Card.new("ace-3", :ace, :spades, 20)
      ]

      prepare_player_hand(
        "drop-new-meld-game",
        "player-0",
        aces ++ [Card.new("k", :king, :clubs, 10)]
      )

      {:ok, _game} = Games.draw_from_deck("drop-new-meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/drop-new-meld-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{
        "card_ids" => Enum.map(aces, & &1.id),
        "target" => "new_meld"
      })

      assert {:ok, game} = Games.get_game("drop-new-meld-game")
      assert [%Meld{cards: cards}] = game.teams.a.melds
      assert Enum.sort(Enum.map(cards, & &1.id)) == ["ace-1", "ace-2", "ace-3"]
      assert has_element?(view, "#own-melds-meld-0")
      refute has_element?(view, "#table-message")
    end

    test "dropping cards that don't form a meld shows the button-flow error", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-bad-new-meld-game", 2, ["player-1", "player-2"])

      kings = [
        Card.new("king-1", :king, :hearts, 10),
        Card.new("king-2", :king, :diamonds, 10),
        Card.new("king-3", :king, :spades, 10)
      ]

      prepare_player_hand("drop-bad-new-meld-game", "player-0", kings)
      {:ok, _game} = Games.draw_from_deck("drop-bad-new-meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/drop-bad-new-meld-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{
        "card_ids" => Enum.map(kings, & &1.id),
        "target" => "new_meld"
      })

      assert has_element?(view, "#table-message", "only allowed for aces and 4s")
      assert {:ok, game} = Games.get_game("drop-bad-new-meld-game")
      assert game.teams.a.melds == []
    end

    test "dropping a red 3 on the team's meld area places it on its own", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-red-three-game", 2, ["player-1", "player-2"])

      red_three = Card.new("red-three", :three, :hearts, 5)
      ace = Card.new("plain-ace", :ace, :spades, 15)

      prepare_player_hand("drop-red-three-game", "player-0", [red_three, ace])
      {:ok, _game} = Games.draw_from_deck("drop-red-three-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/drop-red-three-game")

      assert has_element?(view, "#hand-card-#{red_three.id}[data-red-three]")
      refute has_element?(view, "#hand-card-#{ace.id}[data-red-three]")
      assert has_element?(view, "#own-melds-new-meld-slot", "Place red 3")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{"card_ids" => [red_three.id], "target" => "new_meld"})

      assert has_element?(view, "#own-melds-red-threes #red-three-#{red_three.id}")
      refute has_element?(view, "#hand-card-#{red_three.id}")

      {:ok, game} = Games.get_game("drop-red-three-game")
      assert game.teams.a.red_threes == [red_three]
      assert game.teams.a.melds == []
    end

    test "dropping a red 3 before drawing asks the player to draw first", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-red-three-no-draw-game", 2, ["player-1", "player-2"])
      red_three = Card.new("red-three", :three, :diamonds, 5)
      prepare_player_hand("drop-red-three-no-draw-game", "player-0", [red_three])

      {:ok, view, _html} = live(conn, ~p"/games/drop-red-three-no-draw-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{"card_ids" => [red_three.id], "target" => "new_meld"})

      assert has_element?(view, "#table-message", "Draw a card first.")
      assert has_element?(view, "#hand-card-#{red_three.id}")
    end

    test "dropping several cards on the discard pile or a meld asks for a single card", %{
      conn: conn
    } do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-many-game", 2, ["player-1", "player-2"])
      put_team_melds("drop-many-game", :a, [four_meld()])
      {:ok, game} = Games.draw_from_deck("drop-many-game", "player-0")
      [c1, c2 | _] = Enum.at(game.players, 0).hand

      {:ok, view, _html} = live(conn, ~p"/games/drop-many-game")
      hand = element(view, "#player-hand")

      render_hook(hand, "drop_card", %{"card_ids" => [c1.id, c2.id], "target" => "discard"})
      assert has_element?(view, "#table-message", "Select a single card to discard.")

      render_hook(hand, "drop_card", %{
        "card_ids" => [c1.id, c2.id],
        "target" => "meld",
        "meld_index" => "0"
      })

      assert has_element?(view, "#table-message", "Select a single card to add to a meld.")
      assert {:ok, ^game} = Games.get_game("drop-many-game")
    end

    test "turns dragging off when it isn't the player's turn", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-2"})
      setup_playing_game("drag-off-turn-game", 2, ["player-1", "player-2"])

      {:ok, view, _html} = live(conn, ~p"/games/drag-off-turn-game")

      assert has_element?(view, "#player-hand[data-drag='false']")
    end

    test "dropping a card on the discard pile discards it", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-discard-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.draw_from_deck("drop-discard-game", "player-0")
      card = hd(Enum.at(game.players, 0).hand)

      {:ok, view, _html} = live(conn, ~p"/games/drop-discard-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{"card_ids" => [card.id], "target" => "discard"})

      assert {:ok, game} = Games.get_game("drop-discard-game")
      assert game.turn == 1
      assert hd(game.discard_pile).id == card.id
    end

    test "dropping a card on a team meld adds it to that meld", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-meld-game", 2, ["player-1", "player-2"])
      extra = Card.new("four-4", :four, :clubs, 5)
      put_team_melds("drop-meld-game", :a, [four_meld()])
      prepare_player_hand("drop-meld-game", "player-0", [extra, Card.new("k", :king, :clubs, 10)])
      {:ok, _game} = Games.draw_from_deck("drop-meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/drop-meld-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{
        "card_ids" => [extra.id],
        "target" => "meld",
        "meld_index" => "0"
      })

      assert {:ok, game} = Games.get_game("drop-meld-game")
      assert Enum.any?(hd(game.teams.a.melds).cards, &(&1.id == extra.id))
      refute Enum.any?(Enum.at(game.players, 0).hand, &(&1.id == extra.id))
      assert has_element?(view, "#table-card-#{extra.id}")
    end

    test "dropping a card that doesn't fit the meld shows the button-flow error", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-bad-meld-game", 2, ["player-1", "player-2"])
      wrong = Card.new("nine", :nine, :hearts, 10)
      put_team_melds("drop-bad-meld-game", :a, [four_meld()])
      prepare_player_hand("drop-bad-meld-game", "player-0", [wrong])
      {:ok, _game} = Games.draw_from_deck("drop-bad-meld-game", "player-0")

      {:ok, view, _html} = live(conn, ~p"/games/drop-bad-meld-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{
        "card_ids" => [wrong.id],
        "target" => "meld",
        "meld_index" => "0"
      })

      assert has_element?(view, "#hand-card-#{wrong.id}")
      assert has_element?(view, "#table-message", "Invalid meld.")
      assert {:ok, game} = Games.get_game("drop-bad-meld-game")
      assert length(hd(game.teams.a.melds).cards) == 3
    end

    test "dropping a card before drawing asks the player to draw first", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      {:ok, game} = setup_playing_game("drop-no-draw-game", 2, ["player-1", "player-2"])
      card = hd(Enum.at(game.players, 0).hand)

      {:ok, view, _html} = live(conn, ~p"/games/drop-no-draw-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{"card_ids" => [card.id], "target" => "discard"})

      assert has_element?(view, "#table-message", "Draw a card first.")
      assert {:ok, %{turn: 0}} = Games.get_game("drop-no-draw-game")
    end

    test "ignores drops when it isn't the player's turn", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-2"})
      {:ok, game} = setup_playing_game("drop-off-turn-game", 2, ["player-1", "player-2"])
      card = hd(Enum.at(game.players, 1).hand)

      {:ok, view, _html} = live(conn, ~p"/games/drop-off-turn-game")

      view
      |> element("#player-hand")
      |> render_hook("drop_card", %{"card_ids" => [card.id], "target" => "discard"})

      refute has_element?(view, "#table-message")
      assert {:ok, ^game} = Games.get_game("drop-off-turn-game")
    end

    test "ignores drops on unknown targets or meld indexes", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"user_id" => "player-1"})
      setup_playing_game("drop-junk-game", 2, ["player-1", "player-2"])
      {:ok, game} = Games.draw_from_deck("drop-junk-game", "player-0")
      card = hd(Enum.at(game.players, 0).hand)

      {:ok, view, _html} = live(conn, ~p"/games/drop-junk-game")
      hand = element(view, "#player-hand")

      render_hook(hand, "drop_card", %{"card_ids" => [card.id], "target" => "deck"})

      render_hook(hand, "drop_card", %{
        "card_ids" => [card.id],
        "target" => "meld",
        "meld_index" => "x"
      })

      render_hook(hand, "drop_card", %{"target" => "discard"})
      render_hook(hand, "drop_card", %{"card_ids" => [], "target" => "discard"})
      render_hook(hand, "drop_card", %{"card_ids" => [1], "target" => "discard"})

      assert {:ok, ^game} = Games.get_game("drop-junk-game")
    end
  end

  defp setup_waiting_game(game_id, player_count, user_ids) do
    {:ok, _record} = Games.create_game_record(game_id, player_count)
    {:ok, _pid} = Games.new_game(game_id, player_count)

    Enum.each(user_ids, fn user_id ->
      {:ok, _game} = Games.join_game(game_id, user_id)
    end)
  end

  # Filling every seat starts the match automatically.
  defp setup_playing_game(game_id, player_count, user_ids) do
    setup_waiting_game(game_id, player_count, user_ids)
    {:ok, %{status: :playing} = game} = Games.get_game(game_id)
    {:ok, game}
  end

  defp put_discard_pile(game_id, pile) do
    {:ok, pid} = Tranca.Games.Supervisor.lookup(game_id)

    :sys.replace_state(pid, fn state ->
      %{state | game: %{state.game | discard_pile: pile}}
    end)
  end

  defp put_team_melds(game_id, team, melds) do
    {:ok, pid} = Tranca.Games.Supervisor.lookup(game_id)

    :sys.replace_state(pid, fn state ->
      teams =
        Map.update!(state.game.teams, team, &%{&1 | melds: melds, first_meld_done: true})

      %{state | game: %{state.game | teams: teams}}
    end)
  end

  defp four_meld(prefix \\ "a") do
    Meld.new([
      Card.new("#{prefix}-four-1", :four, :hearts, 5),
      Card.new("#{prefix}-four-2", :four, :diamonds, 5),
      Card.new("#{prefix}-four-3", :four, :spades, 5)
    ])
  end

  defp prepare_player_hand(game_id, player_id, hand) do
    {:ok, pid} = Tranca.Games.Supervisor.lookup(game_id)

    :sys.replace_state(pid, fn state ->
      game = update_player_hand(state.game, player_id, hand)
      %{state | game: game}
    end)
  end

  defp update_player_hand(game, player_id, hand) do
    players =
      Enum.map(game.players, fn player ->
        if player.id == player_id do
          %{player | hand: hand}
        else
          player
        end
      end)

    %{game | players: players}
  end
end
