import {
  PlusJakartaSans_400Regular,
  PlusJakartaSans_400Regular_Italic,
  PlusJakartaSans_500Medium,
  PlusJakartaSans_600SemiBold,
  PlusJakartaSans_700Bold,
  PlusJakartaSans_700Bold_Italic,
  PlusJakartaSans_800ExtraBold,
  PlusJakartaSans_800ExtraBold_Italic,
  useFonts,
} from '@expo-google-fonts/plus-jakarta-sans';
import Constants from 'expo-constants';
import { Stack } from 'expo-router';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';
import { SafeAreaProvider } from 'react-native-safe-area-context';

import { ConfigMissing, CrashBoundary } from '@/components/CrashBoundary';
import { OfflineBanner } from '@/components/OfflineBanner';
import { WebFrame } from '@/components/WebFrame';
import { showPushesInForeground } from '@/features/push/device';
import { AuthProvider, useAuth } from '@/lib/auth';
import { env } from '@/lib/env';
import { installGlobalErrorLogger } from '@/lib/errorLog';
import { ToastHost } from '@/lib/toast';
import { colors } from '@/theme';

void SplashScreen.preventAutoHideAsync();
showPushesInForeground();
installGlobalErrorLogger();

function RootStack() {
  const { ready, session } = useAuth();
  const [fontsLoaded, fontError] = useFonts({
    PlusJakartaSans_400Regular,
    PlusJakartaSans_400Regular_Italic,
    PlusJakartaSans_500Medium,
    PlusJakartaSans_600SemiBold,
    PlusJakartaSans_700Bold,
    PlusJakartaSans_700Bold_Italic,
    PlusJakartaSans_800ExtraBold,
    PlusJakartaSans_800ExtraBold_Italic,
  });

  const loaded = ready && (fontsLoaded || fontError != null);

  useEffect(() => {
    // A font failure must not leave the app on the splash screen forever.
    if (loaded) void SplashScreen.hideAsync();
  }, [loaded]);

  if (!loaded) return null;

  const signedIn = session !== null;
  return (
    <Stack screenOptions={{ headerShown: false, contentStyle: { backgroundColor: colors.signIn.paper } }}>
      <Stack.Protected guard={!signedIn}>
        <Stack.Screen name="(auth)" />
      </Stack.Protected>
      <Stack.Protected guard={signedIn}>
        <Stack.Screen name="(app)" />
      </Stack.Protected>
    </Stack>
  );
}

export default function RootLayout() {
  // A build without the server address or key cannot do anything: say so plainly instead of failing on every request.
  if (!env.isConfigured) {
    void SplashScreen.hideAsync();
    return (
      <SafeAreaProvider>
        <StatusBar style="dark" />
        <ConfigMissing development={Constants.expoConfig?.extra?.appVariant !== 'production'} />
      </SafeAreaProvider>
    );
  }
  return (
    <SafeAreaProvider>
      <CrashBoundary>
        <AuthProvider>
          <StatusBar style="auto" />
          <WebFrame>
            <RootStack />
            <ToastHost />
            <OfflineBanner />
          </WebFrame>
        </AuthProvider>
      </CrashBoundary>
    </SafeAreaProvider>
  );
}
