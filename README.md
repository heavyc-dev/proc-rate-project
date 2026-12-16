# Proc Rate Project

An addon for WoW Forever that helps measure how often item procs really fire.

Nobody outside the game's developers knows the true proc rates of most items. The Proc Rate
Project works them out from players' combat logs and shares the results with everyone. This addon
makes your logs useful to it:

- turns on combat logging for you, at every login if you like;
- saves what you have equipped, which the combat log does not record;
- reminds you to upload, as often as you choose.

Then upload at **https://proc-rate-project.heavyc.dev**: choose your game folder (the one named
`_forever_`) and the page does the rest. Logs are read in your browser; only name-free totals are
sent.

## Install

1. Download the latest zip from [Releases](../../releases).
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns`, so that you have
   `AddOns\ProcRates\ProcRates.toc`.
3. Restart the game.

## Use

- The welcome window appears on first login. `/procrates` opens it again.
- Left-click the minimap button to turn combat logging on or off. Right-click opens the window.
- Your gear is written to disk when you log out or `/reload`, so upload after one of those.

## License

MIT
