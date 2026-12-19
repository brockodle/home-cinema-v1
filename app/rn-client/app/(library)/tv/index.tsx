import React from 'react';
import { useRouter } from 'expo-router';
import { LibraryBrowseGrid } from '../../../src/components/LibraryBrowseGrid';
import {
  rowRoot,
  rowTitle,
  tvHubEpisodes,
  tvHubPaths,
} from '../../../src/catalog/browseCommon';

/** TV — `GET /api/library/browse?category=tv` show hubs (Flutter TV tab). */
export default function TvScreen() {
  const router = useRouter();
  return (
    <LibraryBrowseGrid
      category="tv"
      onOpenRow={(row) => {
        const title = rowTitle(row);
        const paths = tvHubPaths(row);
        const eps = tvHubEpisodes(row);
        const root =
          typeof row._tvHubRoot === 'number' ? row._tvHubRoot : rowRoot(row);
        router.push({
          pathname: '/tv/show',
          params: {
            title,
            root: String(root),
            // Slim hubs may omit episodes — hub screen re-fetches fat browse.
            paths: paths.length ? JSON.stringify(paths.slice(0, 200)) : '',
            episodeCount: String(eps.length || paths.length || 0),
          },
        });
      }}
    />
  );
}
