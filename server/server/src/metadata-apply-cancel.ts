let metadataApplyCancelRequested = false;

export function requestMetadataApplyCancel(): void {
  metadataApplyCancelRequested = true;
}

export function resetMetadataApplyCancel(): void {
  metadataApplyCancelRequested = false;
}

export function isMetadataApplyCancelRequested(): boolean {
  return metadataApplyCancelRequested;
}

export function throwIfMetadataApplyCancelled(): void {
  if (metadataApplyCancelRequested) {
    throw new Error("catalog_cancelled");
  }
}
