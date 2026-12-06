import { Image } from 'expo-image';
import { View } from 'react-native';

import { t } from '@/i18n';

// The approved DHA crest (DHA-Works-UI/assets/dha-crest.png), shown whole (object-fit: contain) as in the designs.
const source = require('../../assets/images/crest.png');

export function Crest({ size = 96, round = false }: { size?: number; round?: boolean }) {
  return (
    <Image
      source={source}
      contentFit="contain"
      style={{ width: size, height: size, borderRadius: round ? size / 2 : 0 }}
      accessibilityLabel={t('app.crestLabel')}
    />
  );
}

// The seal filling a whole circle, edge to edge: no white disc, no ring, no ribbon corners. crest.png is 384 x 384 with a
// transparent background; its round seal is centred at (194.5, 176) and is about 333 px across, so the picture is scaled and
// shifted until that circle is the container, which clips everything outside it (measured 6 Dec 2026).
const SEAL = { size: 384, cx: 194.5, cy: 176, diameter: 333 };

export function CrestSeal({ size = 120 }: { size?: number }) {
  const scale = size / SEAL.diameter;
  return (
    <View style={{ width: size, height: size, borderRadius: size / 2, overflow: 'hidden' }} accessible accessibilityLabel={t('app.crestLabel')}>
      <Image
        source={source}
        contentFit="fill"
        style={{ position: 'absolute', width: SEAL.size * scale, height: SEAL.size * scale, left: size / 2 - SEAL.cx * scale, top: size / 2 - SEAL.cy * scale }}
      />
    </View>
  );
}
