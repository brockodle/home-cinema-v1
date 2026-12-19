import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  absolutizeTvdbArtworkUrl,
  artworksFromSeriesArtworksPayload,
  isTvdbSeriesBannerBackdropUrl,
  isTvdbSeriesHeroBackdropUrl,
  isTvdbSeriesTitleLogoUrl,
  isTvdbSeriesV4BackgroundUrl,
  isTvdbSeriesV4BannerUrl,
  pickFirstSeriesBackgroundUrl,
  sanitizeTvdbSeriesBackdropUrl,
  sanitizeTvdbSeriesLogoUrl,
  extractTvdbSeriesIdFromArtworkUrl,
} from "./tvdb-client.js";

describe("absolutizeTvdbArtworkUrl", () => {
  it("expands TVDB season banner paths", () => {
    assert.equal(
      absolutizeTvdbArtworkUrl("/banners/seasons/79216-1-6.jpg"),
      "https://artworks.thetvdb.com/banners/seasons/79216-1-6.jpg"
    );
    assert.equal(
      absolutizeTvdbArtworkUrl("banners/seasons/79216-1-6.jpg"),
      "https://artworks.thetvdb.com/banners/seasons/79216-1-6.jpg"
    );
    assert.equal(
      absolutizeTvdbArtworkUrl("graphical/5d6108db6816a.jpg"),
      "https://artworks.thetvdb.com/graphical/5d6108db6816a.jpg"
    );
  });

  it("passes through absolute URLs", () => {
    const url = "https://artworks.thetvdb.com/banners/seasons/79216-2-1.jpg";
    assert.equal(absolutizeTvdbArtworkUrl(url), url);
  });
});

describe("pickFirstSeriesBackgroundUrl", () => {
  it("returns the first type-3 background in artworks array order", () => {
    const url = pickFirstSeriesBackgroundUrl([
      { type: 1, score: 99, image: "/banners/graphical/banner.jpg" },
      {
        type: 3,
        score: 1,
        image: "banners/fanart/original/71470-28.jpg",
      },
      {
        type: 3,
        score: 50,
        image: "banners/fanart/original/71470-99.jpg",
      },
    ]);
    assert.equal(
      url,
      "https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg"
    );
  });

  it("accepts TVDB v4 type objects", () => {
    const url = pickFirstSeriesBackgroundUrl([
      { type: { id: 1, name: "Banner" }, image: "/banners/graphical/banner.jpg" },
      {
        type: { id: 3, name: "Background" },
        image: "banners/fanart/original/71470-28.jpg",
      },
    ]);
    assert.equal(
      url,
      "https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg"
    );
  });

  it("ignores banners and fanart when no background exists", () => {
    assert.equal(
      pickFirstSeriesBackgroundUrl([
        { type: 1, score: 10, image: "/banners/graphical/banner.jpg" },
        { type: 13, score: 20, image: "/banners/fanart/fan.jpg" },
      ]),
      null
    );
  });

  it("prefers fanart/original over v4 backgrounds in array order", () => {
    const url = pickFirstSeriesBackgroundUrl([
      {
        type: 3,
        score: 100002,
        image: "banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg",
      },
      {
        type: 3,
        score: 100001,
        image: "banners/fanart/original/71470-28.jpg",
      },
    ]);
    assert.equal(
      url,
      "https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg"
    );
  });

  it("falls back to v4 backgrounds when no fanart exists", () => {
    const url = pickFirstSeriesBackgroundUrl([
      { type: 1, image: "banners/v4/series/371980/banners/67d3854a3f3f2.jpg" },
      {
        type: 3,
        image: "banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg",
      },
    ]);
    assert.equal(
      url,
      "https://artworks.thetvdb.com/banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg"
    );
  });
});

describe("sanitizeTvdbSeriesBackdropUrl", () => {
  it("drops graphical banner URLs mis-stored as backdrop", () => {
    assert.equal(
      sanitizeTvdbSeriesBackdropUrl(
        "https://artworks.thetvdb.com/banners/graphical/313815-g.jpg"
      ),
      null
    );
    assert.equal(
      isTvdbSeriesBannerBackdropUrl(
        "https://artworks.thetvdb.com/banners/graphical/313815-g.jpg"
      ),
      true
    );
  });

  it("keeps backgrounds/ and fanart/original URLs", () => {
    const bg = "https://artworks.thetvdb.com/backgrounds/series/123.jpg";
    const fanart =
      "https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg";
    const v4Bg =
      "https://artworks.thetvdb.com/banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg";
    assert.equal(sanitizeTvdbSeriesBackdropUrl(bg), bg);
    assert.equal(sanitizeTvdbSeriesBackdropUrl(fanart), fanart);
    assert.equal(sanitizeTvdbSeriesBackdropUrl(v4Bg), v4Bg);
    assert.equal(isTvdbSeriesHeroBackdropUrl(fanart), true);
    assert.equal(isTvdbSeriesHeroBackdropUrl(bg), true);
    assert.equal(isTvdbSeriesHeroBackdropUrl(v4Bg), true);
    assert.equal(isTvdbSeriesV4BackgroundUrl(v4Bg), true);
  });

  it("drops v4 thin banner URLs", () => {
    const v4Banner =
      "https://artworks.thetvdb.com/banners/v4/series/371980/banners/67d3854a3f3f2.jpg";
    assert.equal(sanitizeTvdbSeriesBackdropUrl(v4Banner), null);
    assert.equal(isTvdbSeriesV4BannerUrl(v4Banner), true);
    assert.equal(isTvdbSeriesBannerBackdropUrl(v4Banner), true);
    assert.equal(isTvdbSeriesHeroBackdropUrl(v4Banner), false);
  });

  it("parses series id from v4 background URLs", () => {
    assert.equal(
      extractTvdbSeriesIdFromArtworkUrl(
        "https://artworks.thetvdb.com/banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg"
      ),
      "371980"
    );
  });
});

describe("sanitizeTvdbSeriesLogoUrl", () => {
  it("drops fanart mis-labeled as logo", () => {
    assert.equal(
      sanitizeTvdbSeriesLogoUrl(
        "https://artworks.thetvdb.com/banners/fanart/original/78441-2.jpg"
      ),
      null
    );
    assert.equal(isTvdbSeriesTitleLogoUrl("https://artworks.thetvdb.com/banners/fanart/original/78441-2.jpg"), false);
  });

  it("keeps clearlogo URLs", () => {
    const url =
      "https://artworks.thetvdb.com/banners/v4/series/71470/clearlogo/611b5571f1e27.png";
    assert.equal(sanitizeTvdbSeriesLogoUrl(url), url);
    assert.equal(isTvdbSeriesTitleLogoUrl(url), true);
  });
});

describe("artworksFromSeriesArtworksPayload", () => {
  it("reads nested data.artworks from /series/{id}/artworks", () => {
    const list = artworksFromSeriesArtworksPayload({
      data: {
        artworks: [
          { type: 1, image: "/banners/graphical/banner.jpg" },
          { type: 3, image: "banners/fanart/original/71470-28.jpg" },
        ],
      },
    });
    assert.equal(list.length, 2);
    assert.equal(
      pickFirstSeriesBackgroundUrl(list),
      "https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg"
    );
  });
});
