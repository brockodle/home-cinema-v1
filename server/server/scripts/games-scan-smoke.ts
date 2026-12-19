import "../src/env-bootstrap.js";
import { scanSteamLibraries } from "../src/games-library/steam-scanner.js";

async function main() {
  const { rows, summary } = await scanSteamLibraries();
  console.log(
    JSON.stringify(
      {
        librariesFound: summary.librariesFound,
        manifestsParsed: summary.manifestsParsed,
        manifestsSkipped: summary.manifestsSkipped,
        games: rows.length,
        errors: summary.errors.slice(0, 5),
        sample: rows.slice(0, 3).map((r) => ({
          steamAppId: r.steamAppId,
          name: r.name,
        })),
      },
      null,
      2
    )
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
