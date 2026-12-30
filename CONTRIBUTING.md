# Contributing to Midas

This repository is where Midas is developed. Bug reports, ideas and pull requests are welcome.

## Try your change
Copy (or link) the seven folders `Midas`, `Midas_UI`, `Midas_Ledger`, `Midas_Crafting`, `Midas_Snipe`,
`Midas_Shop` and `Midas_Map` into `Interface\AddOns` of your game. Midas works without the last five.

## Who is working on what
- `main` is always the newest checked state of Midas, ahead of the version on CurseForge. Start every
  change from it.
- Before you start, look through the open issues and pull requests. If your topic is free, open an issue
  and say that you take it, or open a draft pull request right away. A draft with one commit is enough:
  it shows the topic is taken and what it touches.
- Our own work runs the same way, so the open pull requests are the full picture.
- You need no write access: fork the repository and open the pull request from your fork. For a quick
  question there is the [Discord](https://discord.gg/CfZgeyxAn5).

## Pull requests
- One topic per pull request, against `main`.
- Say what changes for the player, which client you tested on and what you clicked.
- Every pull request is read before anything runs: first for safety, then for how it fits the clients, the
  look of Midas and the features that are already there. New commits are read again.
- Then the check runs: the Lua files have to compile, and the `.toc` files have to match the folders. It
  attaches a zip you can hand to others for testing.
- The same check on your computer: `pip install lupa`, then `python .github/scripts/midas_build.py`.
- Leave "Allow edits by maintainers" on, small fixes then go straight into your branch.
- Leave version numbers and `CHANGELOG.md` alone, they are set by the maintainer. The same goes for
  everything in `.github`.
- `Midas/Prices.lua` stays the one-line placeholder. The companion app fills it on a player's computer,
  so please do not commit your own copy.

## Rules of the house
- Midas never buys, posts or cancels by itself. Each of these needs a press by the player.
- New extras that have nothing to do with the auction house are off until the player switches them on.
- Extra columns, buttons and lines in an existing view are off by default, and nothing covers another element.
- Code has to run on WoW Forever, Classic Era and TBC Classic.
- Saved data and `MidasAPI` only grow: older data and modules keep working.

An addition of your own may be better off as a module: see the
[module docs](https://midasmarket.app/#/modules).

By contributing you agree that your work is published under the MIT license of this repository.
