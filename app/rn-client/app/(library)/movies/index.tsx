import React from 'react';
import { useRouter } from 'expo-router';
import {
  LibraryBrowseGrid,
  moviePrimaryPath,
} from '../../../src/components/LibraryBrowseGrid';

/** Movies — `GET /api/library/browse?category=movie` (Flutter movies tab). */
export default function MoviesScreen() {
  const router = useRouter();
  return (
    <LibraryBrowseGrid
      category="movie"
      onOpenRow={(row) => {
        const { path, root } = moviePrimaryPath(row);
        if (!path) return;
        router.push({
          pathname: '/item/[path]',
          params: { path, root: String(root), silo: 'movie' },
        });
      }}
    />
  );
}
