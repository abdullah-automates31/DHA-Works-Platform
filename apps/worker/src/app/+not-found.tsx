import { NotFoundScreen } from '@/components/NotFoundScreen';

// Expo Router shows this for any address that matches no screen (an old link, a removed job, a mistyped route).
export default function NotFound() {
  return <NotFoundScreen />;
}
