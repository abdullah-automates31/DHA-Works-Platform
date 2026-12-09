// Push text per notification type and recipient role. Edit wording here only.
//
// A type/role pair that is missing here is not pushed (it stays in the in-app notification list),
// e.g. admin alerts and new_sign_in.

export type Role = "resident" | "worker";

export interface PushContext {
  /** Job title, already trimmed; a neutral fallback when the row has none. */
  job: string;
  /** Full name of the worker the event is about; a neutral fallback when unknown. */
  worker: string;
  /** Quote total in whole rupees, when the event is a quote. */
  total: number | null;
  /** The text DHA staff wrote (a warning, a message or a suspension reason), when the notice has one. */
  message?: string | null;
  /** For a resolved report: "action_taken" or "no_action". Nothing more is ever put in the notice. */
  outcome?: string | null;
  /** The end date of a suspension (ISO text), when it has one. */
  until?: string | null;
  /** For a verification decision: approve, ask_for_changes, visit_hq or reject. */
  decision?: string | null;
  /** DHA dues (migration 0071), in whole rupees: what the worker owes, how much of it is overdue, a payment amount. */
  owed?: number | null;
  overdue?: number | null;
  amount?: number | null;
  /** For a payment DHA decided: confirmed or rejected. */
  status?: string | null;
  /** The job code ("DW-2807") when the notice carries it (expiry and overdue notices, 0098). */
  code?: string | null;
  /** The agreed visit time (ISO text) of an overdue job (0098). */
  start?: string | null;
  /** For an HQ visit notice (0115): true when staff moved a visit that was already booked. */
  moved?: boolean | null;
}

export interface PushText {
  title: string;
  body: string;
}

type Template = (c: PushContext) => PushText;

const rupees = (n: number) => `${n.toLocaleString("en-US")} Rs`;

/** "DW-2807 (Fix the tap)" when the notice carries the job code, otherwise just the job title. */
const named = (c: PushContext) => (c.code ? `${c.code} (${c.job})` : c.job);

/** An agreed visit time in DHA's time zone, for example "Sat, Dec 5, 10:00 AM"; empty when it is missing or unreadable. */
function karachiTime(iso: string | null | undefined): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  return d.toLocaleString("en-US", {
    timeZone: "Asia/Karachi",
    weekday: "short",
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });
}

const resident: Record<string, Template> = {
  job_accepted: (c) => ({
    title: `Your job is accepted by ${c.worker}`,
    body: "Tap to see details",
  }),
  quote_received: (c) => ({
    title: `${c.worker} quoted`,
    body: c.total != null
      ? `${c.worker} quoted ${rupees(c.total)}`
      : `${c.worker} sent a quote for ${c.job}`,
  }),
  quote_revised: (c) => ({
    title: `${c.worker} updated the quote`,
    body: c.total != null
      ? `New price ${
        rupees(c.total)
      }. Check the price and visit time for ${c.job}.`
      : `Check the new price and visit time for ${c.job}.`,
  }),
  time_change_accepted: (c) => ({
    title: `${c.worker} accepted your time`,
    body: `The new arrival time for ${c.job} is on the quote. Open it to accept the quote.`,
  }),
  time_change_countered: (c) => ({
    title: `${c.worker} suggested another time`,
    body: `Check the arrival time for ${c.job}, then accept the quote or ask again.`,
  }),
  time_change_declined: (c) => ({
    title: `${c.worker} cannot come at that time`,
    body: `Their quote for ${c.job} was withdrawn. The job is open for other workers.`,
  }),
  job_closed_no_visit: (c) => ({
    title: "Your job was closed",
    body: `${c.job} was closed because no visit was recorded. You can post it again.`,
  }),
  new_interest: (c) => ({ title: "A worker is interested", body: c.job }),
  job_started: (c) => ({
    title: `Work started by ${c.worker}`,
    body: `${c.job} is started by ${c.worker}`,
  }),
  bill_attached: (c) => ({
    title: `${c.worker} added the material bill`,
    body: `The bill photo for ${c.job} is on your quote. Tap to see it.`,
  }),
  job_completed: (c) => ({
    title: `Work completed by ${c.worker}`,
    body: `${c.job} is completed by ${c.worker}.`,
  }),
  cash_awaiting_you: (c) => ({
    title: "Confirm the cash you paid",
    body: `Record how much you paid ${c.worker} for ${c.job}.`,
  }),
  rate_worker: (c) => ({
    title: `Rate your experience for ${c.job} by ${c.worker}`,
    body: "Tap to leave a review",
  }),
  job_cancelled: (c) => ({
    title: "Job cancelled",
    body: `${c.job} was cancelled.`,
  }),
  cancellation_requested: (c) => ({
    title: "Cancellation requested",
    body: `${c.worker} asked to cancel ${c.job}.`,
  }),
  cancellation_declined: (c) => ({
    title: "Cancellation declined",
    // The staff note is what the requester most needs to read (the in-app notice shows it too).
    body: `Your request to cancel ${c.job} was declined.${c.message ? ` ${short(c.message)}` : ""}`,
  }),
  job_expiring: (c) => ({
    title: "Your job expires soon",
    body: `No worker has taken ${c.job} yet.`,
  }),
  job_expired: (c) => ({
    title: "Job expired",
    body: `${c.job} expired before a worker took it.`,
  }),
  job_stuck: (c) => ({
    title: "Job needs attention",
    body: `${c.job} needs an update.`,
  }),
  worker_replaced_by_staff: (c) => ({
    title: "Your worker was replaced",
    body: `${c.job} is open to workers again.`,
  }),
};

const worker: Record<string, Template> = {
  new_job: (c) => ({ title: "New Job Available", body: c.job }),
  quote_accepted: (c) => ({
    title: "Your quote was accepted",
    body: `${c.job} is scheduled. Tap to see the visit time.`,
  }),
  quote_rejected: (c) => ({
    title: "Quote not accepted",
    body: `The customer did not go ahead with your quote for ${c.job}.`,
  }),
  job_reminder: (c) => ({
    title: "Visit in one hour",
    body: `${c.job} is booked in about an hour. Get ready to leave.`,
  }),
  job_closed_no_visit: (c) => ({
    title: "Job closed: no visit recorded",
    body: `${c.job} was closed because no visit was recorded. If you did the work, contact DHA support.`,
  }),
  time_change_requested: (c) => ({
    title: "The customer asked for another time",
    body: `Open ${c.job} to accept, suggest another time or decline.`,
  }),
  busy_eta_needed: (c) => ({
    title: "Tell the customer how long you need",
    body:
      `You took ${c.job} while another job is in progress. Tap to say how long it will take.`,
  }),
  busy_eta_expired: (c) => ({
    title: "Your quote was withdrawn",
    body:
      `${c.job} is open again, because you did not say how long your current job will take.`,
  }),
  quote_not_selected: (c) => ({
    title: "Job went to another worker",
    body: `${c.job} was given to another worker.`,
  }),
  cash_awaiting_you: (c) => ({
    title: `Your job ${c.job} is completed`,
    body: `${c.job} is completed by you. Collect cash and acknowledge.`,
  }),
  cash_collected: (c) => ({
    title: "Cash recorded",
    body: `${c.job} is closed. Thank you!`,
  }),
  job_cancelled: (c) => ({
    title: "Job cancelled",
    body: `${c.job} was cancelled.`,
  }),
  cancellation_requested: (c) => ({
    title: "Cancellation requested",
    body: `The customer asked to cancel ${c.job}.`,
  }),
  cancellation_declined: (c) => ({
    title: "Cancellation declined",
    // The staff note is what the requester most needs to read (the in-app notice shows it too).
    body: `Your request to cancel ${c.job} was declined.${c.message ? ` ${short(c.message)}` : ""}`,
  }),
  job_expired: (c) => ({ title: "Job expired", body: `${named(c)} expired.` }),
  // The worker side of the 20-hour reminder (0098): sent to a worker who showed interest in, or quoted, a job that is about to expire.
  job_expiring: (c) => ({
    title: "Job expires soon",
    body: `${named(c)} expires soon. Send or check your quote before it closes.`,
  }),
  // A scheduled visit became overdue (0098): sent once, to the assigned worker only. Overdue never closes the job.
  job_overdue: (c) => {
    const when = karachiTime(c.start);
    return {
      title: "Visit overdue",
      body: `${named(c)} was booked for ${when || "an earlier time"} and has not been started. Open it to start the job, or tell DHA if you could not come.`,
    };
  },
  // A complaint about the worker (0099). Nothing about who complained or what was said is ever put in the push.
  report_about_review: () => ({
    title: "A complaint is being reviewed",
    body: "DHA is reviewing a complaint about one of your jobs. Open Reports to see its status.",
  }),
  report_about_closed: () => ({
    title: "Complaint closed",
    body: "DHA closed a complaint about one of your jobs with no action. Open Reports for details.",
  }),
  job_stuck: (c) => ({
    title: "Job needs attention",
    body: `${c.job} needs an update.`,
  }),
};

// Notices from DHA staff, the same wording for residents and workers (report tracking and suspensions, 0053).
// A report notice never says what was done to the other person.
const day = (iso: string) =>
  new Date(iso).toLocaleDateString("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "Asia/Karachi",
  });

// A push shows about two lines; the full text stays in the app.
const short = (text: string, max = 160) =>
  text.length <= max ? text : `${text.slice(0, max - 1).trimEnd()}…`;

const staff: Record<string, Template> = {
  // The decision on a worker or resident application. The reason is what staff wrote for the applicant to read.
  verification_decided: (c) => {
    const why = (fallback: string) => c.message ? short(c.message) : fallback;
    switch (c.decision) {
      case "approve":
        return {
          title: "Your application is approved",
          body: "DHA staff approved your application.",
        };
      case "ask_for_changes":
        return {
          title: "Changes needed",
          body: why("Open the app to see what to fix."),
        };
      case "visit_hq":
        return {
          title: "Please visit the DHA office",
          body: why("Open the app for details."),
        };
      default:
        return {
          title: "Application not approved",
          body: why("Open the app to see why."),
        };
    }
  },
  // The HQ visit time staff booked for an applicant (0115). Only the time is sent, never the staff note.
  hq_visit_scheduled: (c) => {
    const when = karachiTime(c.start);
    return {
      title: c.moved ? "Your DHA office visit was moved" : "Your DHA office visit is booked",
      body: when ? `Please come to the DHA office on ${when}.` : "Open the app to see the time of your visit.",
    };
  },
  report_received: () => ({
    title: "We received your report",
    body: "DHA staff will look at it. You can follow it in My reports.",
  }),
  report_in_review: () => ({
    title: "Your report is being reviewed",
    body: "DHA staff are looking at your report now.",
  }),
  report_resolved: (c) => ({
    title: "Your report is resolved",
    body: c.outcome === "action_taken"
      ? "DHA reviewed your report and took action."
      : "DHA reviewed your report. No action was needed.",
  }),
  report_warning: (c) => ({
    title: "Warning from DHA staff",
    body: c.message || "Open the app to read the message.",
  }),
  staff_message: (c) => ({
    title: "Message from DHA staff",
    body: c.message || "Open the app to read the message.",
  }),
  account_suspended: (c) => ({
    title: "Your account is suspended",
    body: [
      c.message ? `Reason: ${c.message}.` : "Contact DHA staff.",
      c.until
        ? `It ends on ${day(c.until)}.`
        : "DHA staff will tell you when it ends.",
    ].join(" "),
  }),
  account_reactivated: (c) => ({
    title: "Your account is active again",
    body: c.outcome === "expired"
      ? "Your suspension has ended. You can use the app again."
      : "DHA staff reactivated your account. You can use the app again.",
  }),
};
// DHA dues (migration 0071) are for workers only: a customer never owes DHA anything.
const duesForWorker: Record<string, Template> = {
  dues_reminder: (c) => ({
    title: "DHA dues reminder",
    body: (c.overdue ?? 0) > 0
      ? `You have ${
        rupees(c.overdue ?? 0)
      } overdue to DHA. Pay it in My Dues now.`
      : `You owe DHA ${
        rupees(c.owed ?? 0)
      }. Pay it in My Dues before it is due.`,
  }),
  dues_payment_decided: (c) =>
    c.status === "rejected"
      ? {
        title: "Payment not accepted",
        body: c.message
          ? `DHA could not confirm your payment of ${
            rupees(c.amount ?? 0)
          }: ${c.message}`
          : `DHA could not confirm your payment of ${rupees(c.amount ?? 0)}.`,
      }
      : {
        title: "Payment confirmed",
        body: `DHA confirmed your payment of ${rupees(c.amount ?? 0)}.`,
      },
  dues_warning: (c) => ({
    title: "Warning from DHA",
    body: c.message || "Open My Dues to see what you owe.",
  }),
};
Object.assign(resident, staff);
Object.assign(worker, staff);
Object.assign(worker, duesForWorker);

const byRole: Record<Role, Record<string, Template>> = { resident, worker };

/** The push for this row, or null when this type is not pushed to this role. */
export function render(
  type: string,
  role: string,
  context: PushContext,
): PushText | null {
  const table = byRole[role as Role];
  const template = table?.[type];
  return template ? template(context) : null;
}

/** Only residents (customer app) and workers (worker app) get pushes; admins use the web portal. */
export const isRole = (role: string): role is Role =>
  role === "resident" || role === "worker";
