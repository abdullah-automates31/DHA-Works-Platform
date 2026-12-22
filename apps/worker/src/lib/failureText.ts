import { t, type TranslationKey } from '@/i18n';

/** The message under a form that could not be sent. When the server was not reached it adds that nothing typed was lost. */
export function formFailure(key: TranslationKey): string {
  return key.endsWith('.network') ? `${t(key)} ${t('offline.kept')}` : t(key);
}
