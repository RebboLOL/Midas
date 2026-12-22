# Contributing to Midas

This repository is where Midas is developed. Bug reports, ideas and pull requests are welcome.

## Try your change
Copy (or link) the six folders `Midas`, `Midas_UI`, `Midas_Ledger`, `Midas_Crafting`, `Midas_Snipe` and
`Midas_Shop` into `Interface\AddOns` of your game. Midas works without the last four.

## Pull requests
- One topic per pull request, against `main`. For anything larger, open an issue first or ask on the
  [Discord](https://discord.gg/CfZgeyxAn5), so nobody builds the same thing twice.
- Every pull request is checked: the Lua files have to compile, and the `.toc` files have to match the
  folders. The check attaches a zip you can hand to others for testing.
- The same check on your computer: `pip install lupa`, then `python .github/scripts/midas_build.py`.
- Leave version numbers and `CHANGELOG.md` alone, they are set with the release.
- `Midas/Prices.lua` stays the one-line placeholder. The companion app fills it on a player's computer,
  so please do not commit your own copy.

## Rules of the house
- Midas never buys, posts or cancels by itself. Each of these needs a press by the player.
- New extras that have nothing to do with the auction house are off until the player switches them on.
- Code has to run on WoW Forever, Classic Era and TBC Classic.
- Saved data and `MidasAPI` only grow: older data and modules keep working.

An addition of your own may be better off as a module: see the
[module docs](https://midasmarket.app/#/modules).

By contributing you agree that your work is published under the MIT license of this repository.
