defmodule TrancaWeb.UserLive.EmailThrottleTest do
  # Turns the throttle on through the application environment, so it must
  # not run alongside the other (async) tests that request emails.
  use TrancaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Tranca.AccountsFixtures

  setup do
    previous = Application.get_env(:tranca, Tranca.Accounts.EmailThrottle)

    Application.put_env(:tranca, Tranca.Accounts.EmailThrottle,
      enabled: true,
      per_email: {1, :timer.minutes(15)}
    )

    Tranca.RateLimiter.reset()

    on_exit(fn ->
      Application.put_env(:tranca, Tranca.Accounts.EmailThrottle, previous)
      Tranca.RateLimiter.reset()
    end)
  end

  test "login: a second magic link to the same address is refused", %{conn: conn} do
    user = user_fixture()

    {:ok, lv, _html} = live(conn, ~p"/users/log-in")

    {:ok, _lv, _html} =
      form(lv, "#login_form_magic", user: %{email: user.email})
      |> render_submit()
      |> follow_redirect(conn, ~p"/users/log-in")

    {:ok, lv, _html} = live(conn, ~p"/users/log-in")

    html =
      form(lv, "#login_form_magic", user: %{email: user.email})
      |> render_submit()

    assert html =~ "Too many emails were requested"
  end

  test "registration: refused without creating the account", %{conn: conn} do
    email = unique_user_email()

    {:ok, lv, _html} = live(conn, ~p"/users/log-in")

    {:ok, _lv, _html} =
      form(lv, "#login_form_magic", user: %{email: email})
      |> render_submit()
      |> follow_redirect(conn, ~p"/users/log-in")

    {:ok, lv, _html} = live(conn, ~p"/users/register")

    html =
      form(lv, "#registration_form", user: %{email: email})
      |> render_submit()

    assert html =~ "Too many emails were requested"
    refute Tranca.Accounts.get_user_by_email(email)
  end
end
