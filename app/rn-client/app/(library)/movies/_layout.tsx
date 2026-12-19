import { Stack } from 'expo-router';

export default function MoviesStackLayout() {
  return (
    <Stack
      screenOptions={{
        headerShown: false,
        contentStyle: { backgroundColor: '#0A0C12' },
        animation: 'fade',
        animationDuration: 220,
      }}
    />
  );
}
