import type { Href } from 'expo-router';

type GoBackRouter = {
  canGoBack: () => boolean;
  back: () => void;
  replace: (href: Href) => void;
};

/**
 * Avoid Expo's "GO_BACK was not handled" when the stack has no history
 * (cold open, auth replace, dock → now-playing, modal-only entry).
 */
export function safeGoBack(
  router: GoBackRouter,
  fallbackHref: Href = '/(library)/home'
): void {
  if (router.canGoBack()) {
    router.back();
    return;
  }
  router.replace(fallbackHref);
}
