import { Platform } from 'react-native';

/**
 * RN Web has no native animated driver — `useNativeDriver: true` only warns.
 * Use this for all Animated.timing / spring / parallel configs.
 */
export const useNativeDriver = Platform.OS !== 'web';
