# SPDX-License-Identifier: GPL-3.0-or-later
"""Hide combat glow: Blizzard's red status glow and its threat glow are hidden right after Blizzard shows them; the gold
resting glow stays; switched off, they come back at once."""

from helpers import ev, login

MAIN = "PlayerFrame.PlayerFrameContent.PlayerFrameContentMain"
STATUS = f"{MAIN}.StatusTexture"
FLASH = "PlayerFrame.PlayerFrameContainer.FrameFlash"


def shown(addon, glow):
    return ev(addon, f"{glow}:IsShown()")


def in_combat(addon, on):
    addon.run(f"PlayerFrame.inCombat = {'1' if on else 'false'}")


def test_on_by_default(addon):
    login(addon)
    assert ev(addon, "ns.db.hideCombatGlow") is True


def test_the_red_status_glow_and_the_threat_glow_are_hidden_after_blizzard_shows_them(addon):
    login(addon)
    in_combat(addon, True)
    addon.run(f"{STATUS}:Show() {FLASH}:Show()")
    assert not shown(addon, STATUS), "combat glow not hidden"
    assert not shown(addon, FLASH), "threat glow not hidden"


def test_the_gold_resting_glow_stays(addon):
    login(addon)
    in_combat(addon, False)
    addon.run(f"{STATUS}:Show()")
    assert shown(addon, STATUS), "resting glow hidden"


def test_switched_off_the_combat_glow_is_back_at_once_and_the_threat_glow_on_its_next_show(addon):
    login(addon)
    in_combat(addon, True)
    addon.run(f"{STATUS}:Show() {FLASH}:Show()")
    addon.run("ns.db.hideCombatGlow = false ns.UpdateCombatGlow()")
    assert shown(addon, STATUS), "combat glow not back when turned off"
    addon.run(f"{FLASH}:Show()")
    assert shown(addon, FLASH), "threat glow still hidden when off"


def test_switched_back_on_hides_a_shown_threat_glow_at_once(addon):
    login(addon)
    addon.run("ns.db.hideCombatGlow = false ns.UpdateCombatGlow()")
    addon.run(f"{FLASH}:Show()")
    assert shown(addon, FLASH)
    addon.run("ns.db.hideCombatGlow = true ns.UpdateCombatGlow()")
    assert not shown(addon, FLASH), "threat glow not hidden at once"


def test_it_only_acts_on_what_blizzard_shows_not_on_its_own_state(addon):
    """Nothing of Blizzard's is replaced or re-scripted: hiding is a hook on Show, so no field is written to its frames."""
    login(addon)
    assert ev(addon, "STUB.state(PlayerFrame).scripts.OnUpdate") is None
    assert addon.taint == []
