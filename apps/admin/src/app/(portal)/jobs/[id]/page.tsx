import { JobView } from '@/features/jobs/JobView';

export const metadata = { title: 'Job' };

export default async function JobPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ done?: string }> }) {
  return <JobView id={(await params).id} done={(await searchParams).done} />;
}
