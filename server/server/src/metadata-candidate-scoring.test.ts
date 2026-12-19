import { describe, expect, it } from "vitest";
import { movieMatchScore } from "./tmdb-client.js";
import { tvdbSeriesMatchScore } from "./tvdb-client.js";

describe("metadata candidate scoring", () => {
  it("ranks Legend (1985) above I Am Legend for year-hinted search", () => {
    const legend1985 = {
      id: 1,
      title: "Legend",
      release_date: "1985-04-18",
    };
    const iAmLegend = {
      id: 2,
      title: "I Am Legend",
      release_date: "2007-12-14",
    };
    const search = "Legend";
    const year = 1985;
    const s1985 = movieMatchScore(legend1985, search, year);
    const s2007 = movieMatchScore(iAmLegend, search, year);
    expect(s1985).toBeGreaterThan(s2007);
  });

  it("ranks exact title match higher than partial for TVDB", () => {
    const legend = { tvdbId: "1", name: "Legend", firstAirYear: 1985 };
    const other = { tvdbId: "2", name: "The Legend of Billie Jean", firstAirYear: 1985 };
    const search = "Legend";
    const year = 1985;
    expect(tvdbSeriesMatchScore(legend, search, year)).toBeGreaterThan(
      tvdbSeriesMatchScore(other, search, year)
    );
  });
});
