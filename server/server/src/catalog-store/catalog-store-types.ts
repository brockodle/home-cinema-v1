import type { CatalogItem, CatalogMeta, CatalogPayload } from "../library-catalog.js";
import type {
  LibraryBrowseCategory,
  LibraryBrowseResult,
} from "../library-browse.js";

export type CatalogMetaPatch = Partial<
  Pick<CatalogMeta, "musicLocalPassComplete" | "musicLibraryScanVersion">
>;

export type PersistCatalogOptions = {
  metaPatch?: CatalogMetaPatch;
  prevItems?: CatalogItem[];
};

export interface CatalogStore {
  readonly mode: "sqlite";
  init(): Promise<void>;
  readPayload(): CatalogPayload | null;
  readMeta(): CatalogMeta | null;
  persistPayload(
    payload: CatalogPayload,
    opts?: PersistCatalogOptions
  ): void;
  getItem(root: number, normPath: string): CatalogItem | null;
  queryBrowse(opts: {
    category: LibraryBrowseCategory;
    letter?: string | null;
    offset: number;
    limit?: number;
    q?: string | null;
    slim?: boolean;
  }): LibraryBrowseResult;
  getMetadata(cacheKey: string): unknown | null;
  setMetadata(cacheKey: string, value: unknown): void;
  deleteMetadata(cacheKey: string): void;
}
