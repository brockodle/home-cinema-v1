export type RomDelivery = "browser" | "download";

export type RomEntry = {
  id: string;
  platform: string;
  filename: string;
  relativePath: string;
  size: number;
  status: "ready" | "missing_rom";
  emulatorKey: string;
  delivery: RomDelivery;
  streamUrl: string;
  emulatorJsCore: string | null;
  updatedAt: string;
  playCount: number;
  lastLaunchedAt: string | null;
};

export type RomCatalogFile = {
  version: 1;
  scannedAt: string;
  romRoot: string;
  streamThresholdBytes: number;
  entries: Record<string, RomEntry>;
};

export type RomScanSummary = {
  platformsFound: string[];
  romsFound: number;
  placeholdersSkipped: number;
  incompleteSkipped: number;
  errors: string[];
};

export type BiosEntry = {
  name: string;
  size: number;
  url: string;
};
