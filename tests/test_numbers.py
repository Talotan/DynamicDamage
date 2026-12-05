# SPDX-License-Identifier: GPL-3.0-or-later
"""Hit numbers on the portrait: what they say, their colour and rise, and Blizzard's own portrait text staying out of
the way while ours is on."""

from helpers import ev, hit, login, number

HIT_TEXT = "PlayerFrame.PlayerFrameContent.PlayerFrameContentMain.HitIndicator.HitText"
GROUP = "STUB.state(ns.numRise).parent"  # the animation group the rise plays in


def colour(addon):
    r, g, b, _ = addon.run(
        "return STUB.state(ns.numText).textColor[1], STUB.state(ns.numText).textColor[2], "
        "STUB.state(ns.numText).textColor[3], 1"
    )
    return [r, g, b]


def has_updater(addon):
    return ev(addon, "STUB.state(ns.numHolder).scripts.OnUpdate") is not None


def test_a_hit_shows_its_amount(addon):
    login(addon)
    hit(addon, 16, 1234, flag="CRITICAL")
    assert number(addon) == "1234"
    assert ev(addon, "ns.numHolder:IsShown()")


def test_a_dodge_and_a_parry_say_so(addon):
    login(addon)
    hit(addon, 1, 0, "DODGE")
    assert number(addon) == "Dodge"
    hit(addon, 1, 0, "PARRY")
    assert number(addon) == "Parry"


def test_a_secret_amount_still_shows(addon):
    login(addon)
    hit(addon, 4, addon.secret(500))
    assert addon.STUB.isSecret(number(addon)), "the secret amount did not reach the text"
    assert addon.STUB.reveal(number(addon)) == 500


def test_a_secret_action_shows_nothing_new(addon):
    login(addon)
    hit(addon, 4, addon.secret(500))
    hit(addon, 4, 10, addon.secret("WOUND"))
    assert addon.STUB.isSecret(number(addon)) and addon.STUB.reveal(number(addon)) == 500


def test_numbers_off_shows_none(addon):
    login(addon)
    hit(addon, 4, 500)
    addon.run("ns.db.numbers = false ns.UpdateBlizzardNumbers()")
    hit(addon, 1, 0, "PARRY")
    assert number(addon) == "500", "numbers off still shows"
    assert not has_updater(addon)


def test_the_text_colour_follows_the_school_and_colours_off_is_white(addon):
    login(addon)
    addon.run("ns.Test('fire')")
    assert colour(addon) == [1, 0.5, 0], "fire's number is its orange"
    addon.run("ns.db.numColours = false")
    addon.run("ns.Test('fire')")
    assert colour(addon) == [1, 1, 1], "Colours off still tints"


def test_physical_damage_is_white(addon):
    login(addon)
    hit(addon, 1, 300)
    assert colour(addon) == [1, 1, 1]


def test_test_numbers_are_random(addon):
    login(addon)
    seen = set()
    for _ in range(20):
        addon.run("ns.Test('fire')")
        seen.add(int(number(addon)))
    assert all(120 <= n <= 1499 for n in seen), sorted(seen)
    assert len(seen) >= 10, f"test numbers are not random: {sorted(seen)}"


# the rise ---------------------------------------------------------------------------------------------------------------


def rising(addon):
    return ev(addon, f"{GROUP}:IsPlaying()")


def test_the_number_rises_by_default_and_the_rise_is_a_translation_up(addon):
    login(addon)
    addon.run("ns.Test('fire')")
    addon.tick(1 / 60, 10)
    assert rising(addon)
    offset = addon.to_py(addon.run("return STUB.state(ns.numRise).SetOffset"))
    assert offset[0] == 0 and offset[1] > 0
    assert offset[1] == ev(addon, "ns.fx.geo.P * 0.12")


def test_scrolling_off_means_no_rise(addon):
    login(addon, numScroll=False)
    addon.run("ns.Test('fire')")
    addon.tick(1 / 60, 10)
    assert not rising(addon), "Scrolling off still rises"
    assert ev(addon, "ns.numHolder:IsShown()")


def test_scrolling_back_on_rises_again(addon):
    login(addon, numScroll=False)
    addon.run("ns.Test('fire')")
    addon.tick(1 / 60, 90)
    addon.run("ns.db.numScroll = true ns.Test('fire')")
    addon.tick(1 / 60, 10)
    assert rising(addon)


# the holder's update only while a number shows -------------------------------------------------------------------------


def test_the_holders_update_runs_only_while_a_number_shows(addon):
    login(addon)
    assert not has_updater(addon)
    addon.run("ns.PreviewNumber()")
    assert has_updater(addon), "no OnUpdate while it shows"
    addon.tick(1 / 60, 120)
    assert not has_updater(addon), "the holder kept its OnUpdate at rest"
    assert not ev(addon, "ns.numHolder:IsShown()")
    assert not rising(addon), "the rise was never stopped"


def test_a_number_that_waits_for_a_projectile_starts_late(addon):
    login(addon)
    addon.run("ns.Test('arcane')")  # the missile lands after its flight; its number waits for it
    assert ev(addon, "ns.numText:GetText()") is not None
    addon.tick(1 / 60, 3)
    assert ev(addon, "STUB.state(ns.numText).alpha") == 0, "the number showed before the missile landed"
    addon.tick(1 / 60, 30)
    assert ev(addon, "STUB.state(ns.numText).alpha") > 0


# Blizzard's own text ----------------------------------------------------------------------------------------------------


def test_blizzards_hit_text_is_hidden_while_ours_is_on(addon):
    login(addon)
    addon.run(f"{HIT_TEXT}:Show()")
    assert not ev(addon, f"{HIT_TEXT}:IsShown()"), "Blizzard's hit text shows under ours"


def test_blizzards_hit_text_is_back_when_ours_is_off(addon):
    login(addon)
    addon.run("ns.db.numbers = false ns.UpdateBlizzardNumbers()")
    addon.run(f"{HIT_TEXT}:Show()")
    assert ev(addon, f"{HIT_TEXT}:IsShown()"), "Blizzard's hit text is still hidden with ours off"


def test_turning_ours_on_hides_blizzards_at_once(addon):
    login(addon)
    addon.run("ns.db.numbers = false ns.UpdateBlizzardNumbers()")
    addon.run(f"{HIT_TEXT}:Show()")
    addon.run("ns.db.numbers = true ns.UpdateBlizzardNumbers()")
    assert not ev(addon, f"{HIT_TEXT}:IsShown()")
