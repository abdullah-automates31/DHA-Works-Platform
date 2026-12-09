import { assertEquals } from "@std/assert";
import { render } from "./templates.ts";

const ctx = { job: "Fix AC", worker: "Ahmed Khan", total: 2500 };

Deno.test("customer trail uses the agreed wording", () => {
  assertEquals(render("job_accepted", "resident", ctx), {
    title: "Your job is accepted by Ahmed Khan",
    body: "Tap to see details",
  });
  assertEquals(render("quote_received", "resident", ctx), {
    title: "Ahmed Khan quoted",
    body: "Ahmed Khan quoted 2,500 Rs",
  });
  assertEquals(render("quote_revised", "resident", ctx), {
    title: "Ahmed Khan updated the quote",
    body: "New price 2,500 Rs. Check the price and visit time for Fix AC.",
  });
  assertEquals(render("quote_revised", "worker", ctx), null);
  assertEquals(render("job_started", "resident", ctx), {
    title: "Work started by Ahmed Khan",
    body: "Fix AC is started by Ahmed Khan",
  });
  assertEquals(render("job_completed", "resident", ctx), {
    title: "Work completed by Ahmed Khan",
    body: "Fix AC is completed by Ahmed Khan.",
  });
  assertEquals(
    render("rate_worker", "resident", ctx)?.title,
    "Rate your experience for Fix AC by Ahmed Khan",
  );
});

Deno.test("worker trail uses the agreed wording", () => {
  assertEquals(render("new_job", "worker", ctx), {
    title: "New Job Available",
    body: "Fix AC",
  });
  assertEquals(render("cash_awaiting_you", "worker", ctx), {
    title: "Your job Fix AC is completed",
    body: "Fix AC is completed by you. Collect cash and acknowledge.",
  });
});

Deno.test("quote without a known amount still reads well", () => {
  assertEquals(
    render("quote_received", "resident", { ...ctx, total: null })?.body,
    "Ahmed Khan sent a quote for Fix AC",
  );
});

Deno.test("types and roles without a template are not pushed", () => {
  assertEquals(render("new_sign_in", "resident", ctx), null);
  assertEquals(render("new_job", "resident", ctx), null);
  assertEquals(render("job_stuck", "admin", ctx), null);
});

Deno.test("report tracking notices are generic and never name the other person or the punishment", () => {
  for (const role of ["resident", "worker"]) {
    assertEquals(
      render("report_received", role, ctx)?.title,
      "We received your report",
    );
    assertEquals(
      render("report_in_review", role, ctx)?.title,
      "Your report is being reviewed",
    );
    assertEquals(
      render("report_resolved", role, { ...ctx, outcome: "action_taken" })
        ?.body,
      "DHA reviewed your report and took action.",
    );
    assertEquals(
      render("report_resolved", role, { ...ctx, outcome: "no_action" })?.body,
      "DHA reviewed your report. No action was needed.",
    );
    // an unknown or missing outcome reads as "no action" rather than guessing
    assertEquals(
      render("report_resolved", role, ctx)?.body,
      "DHA reviewed your report. No action was needed.",
    );
  }
  const all = JSON.stringify([
    render("report_received", "worker", ctx),
    render("report_in_review", "worker", ctx),
    render("report_resolved", "worker", { ...ctx, outcome: "action_taken" }),
  ]).toLowerCase();
  for (const word of ["suspend", "warning", "ahmed khan", "fix ac"]) {
    assertEquals(all.includes(word), false, word);
  }
});

Deno.test("staff warnings, messages and suspensions are pushed with a neutral fallback", () => {
  assertEquals(
    render("report_warning", "worker", { ...ctx, message: "Be on time" }),
    {
      title: "Warning from DHA staff",
      body: "Be on time",
    },
  );
  assertEquals(
    render("staff_message", "resident", ctx)?.body,
    "Open the app to read the message.",
  );
  assertEquals(
    render("account_suspended", "worker", {
      ...ctx,
      message: "Rude behaviour",
      until: "2026-11-21T10:00:00Z",
    })?.body,
    "Reason: Rude behaviour. It ends on 21 Nov 2026.",
  );
  assertEquals(
    render("account_suspended", "resident", {
      ...ctx,
      message: "Rude behaviour",
    })?.body,
    "Reason: Rude behaviour. DHA staff will tell you when it ends.",
  );
  assertEquals(
    render("account_suspended", "worker", ctx)?.body,
    "Contact DHA staff. DHA staff will tell you when it ends.",
  );
  assertEquals(
    render("account_reactivated", "worker", { ...ctx, outcome: "expired" })
      ?.body,
    "Your suspension has ended. You can use the app again.",
  );
  assertEquals(
    render("account_reactivated", "worker", ctx)?.body,
    "DHA staff reactivated your account. You can use the app again.",
  );
});

Deno.test("a verification decision pushes the reason staff wrote, so the person knows what to fix", () => {
  for (const role of ["resident", "worker"]) {
    assertEquals(
      render("verification_decided", role, {
        ...ctx,
        decision: "ask_for_changes",
        message: "Upload a clear photo of your CNIC.",
      }),
      { title: "Changes needed", body: "Upload a clear photo of your CNIC." },
    );
    assertEquals(
      render("verification_decided", role, {
        ...ctx,
        decision: "ask_for_changes",
        message: "Utility bill must be less than 3 months old.",
      })?.body,
      "Utility bill must be less than 3 months old.",
    );
    assertEquals(
      render("verification_decided", role, {
        ...ctx,
        decision: "visit_hq",
        message: "Bring your original CNIC.",
      }),
      {
        title: "Please visit the DHA office",
        body: "Bring your original CNIC.",
      },
    );
    assertEquals(
      render("verification_decided", role, {
        ...ctx,
        decision: "reject",
        message: "CNIC does not match.",
      }),
      {
        title: "Application not approved",
        body: "CNIC does not match.",
      },
    );
    assertEquals(
      render("verification_decided", role, { ...ctx, decision: "approve" }),
      {
        title: "Your application is approved",
        body: "DHA staff approved your application.",
      },
    );
  }
});

Deno.test("a decision without a reason still reads well, and a long reason is cut for the push", () => {
  assertEquals(
    render("verification_decided", "worker", {
      ...ctx,
      decision: "ask_for_changes",
    })?.body,
    "Open the app to see what to fix.",
  );
  assertEquals(
    render("verification_decided", "worker", { ...ctx, decision: "reject" })
      ?.body,
    "Open the app to see why.",
  );
  assertEquals(
    render("verification_decided", "worker", ctx)?.title,
    "Application not approved",
  );
  const long = "Please upload a clear photo. ".repeat(40);
  const body = render("verification_decided", "resident", {
    ...ctx,
    decision: "ask_for_changes",
    message: long,
  })?.body ?? "";
  assertEquals(body.length <= 160, true);
  assertEquals(body.endsWith("…"), true);
});

Deno.test("a busy worker is asked how long the current job will take, and told when the quote is withdrawn", () => {
  assertEquals(render("busy_eta_needed", "worker", ctx), {
    title: "Tell the customer how long you need",
    body:
      "You took Fix AC while another job is in progress. Tap to say how long it will take.",
  });
  assertEquals(render("busy_eta_expired", "worker", ctx), {
    title: "Your quote was withdrawn",
    body:
      "Fix AC is open again, because you did not say how long your current job will take.",
  });
  // the customer is not pushed for either: the quote reaches them only after the worker answers
  assertEquals(render("busy_eta_needed", "resident", ctx), null);
  assertEquals(render("busy_eta_expired", "resident", ctx), null);
});

Deno.test("a worker is reminded an hour before a visit; the customer gets no reminder push", () => {
  assertEquals(render("job_reminder", "worker", ctx), {
    title: "Visit in one hour",
    body: "Fix AC is booked in about an hour. Get ready to leave.",
  });
  assertEquals(render("job_reminder", "resident", ctx), null);
});

Deno.test("dues notices: reminder, payment decision and warning go to the worker only", () => {
  assertEquals(
    render("dues_reminder", "worker", { ...ctx, owed: 350, overdue: 0 }),
    {
      title: "DHA dues reminder",
      body: "You owe DHA 350 Rs. Pay it in My Dues before it is due.",
    },
  );
  assertEquals(
    render("dues_reminder", "worker", { ...ctx, owed: 350, overdue: 50 })?.body,
    "You have 50 Rs overdue to DHA. Pay it in My Dues now.",
  );
  assertEquals(
    render("dues_payment_decided", "worker", {
      ...ctx,
      status: "confirmed",
      amount: 250,
    }),
    {
      title: "Payment confirmed",
      body: "DHA confirmed your payment of 250 Rs.",
    },
  );
  assertEquals(
    render("dues_payment_decided", "worker", {
      ...ctx,
      status: "rejected",
      amount: 250,
      message: "Transaction not found",
    }),
    {
      title: "Payment not accepted",
      body:
        "DHA could not confirm your payment of 250 Rs: Transaction not found",
    },
  );
  assertEquals(
    render("dues_warning", "worker", {
      ...ctx,
      message: "Please pay this week.",
    }),
    {
      title: "Warning from DHA",
      body: "Please pay this week.",
    },
  );
  assertEquals(
    render("dues_warning", "worker", ctx)?.body,
    "Open My Dues to see what you owe.",
  );
  for (
    const type of ["dues_reminder", "dues_payment_decided", "dues_warning"]
  ) {
    assertEquals(
      render(type, "resident", ctx),
      null,
      `${type} is never pushed to a customer`,
    );
  }
});

Deno.test("the customer and the worker are told about a request for another arrival time", () => {
  assertEquals(render("time_change_requested", "worker", ctx)?.title, "The customer asked for another time");
  assertEquals(render("time_change_requested", "resident", ctx), null);
  assertEquals(render("time_change_accepted", "resident", ctx)?.title.endsWith("accepted your time"), true);
  assertEquals(render("time_change_countered", "resident", ctx)?.title.endsWith("suggested another time"), true);
  assertEquals(render("time_change_declined", "resident", ctx)?.title.endsWith("cannot come at that time"), true);
  assertEquals(render("time_change_declined", "worker", ctx), null);
});

Deno.test("a job closed with no visit is explained to both people", () => {
  assertEquals(render("job_closed_no_visit", "resident", ctx)?.title, "Your job was closed");
  assertEquals(render("job_closed_no_visit", "worker", ctx)?.title, "Job closed: no visit recorded");
});

Deno.test("a worker is warned before an open job expires; the resident reminder is unchanged (0098)", () => {
  const withCode = { ...ctx, code: "DW-2807" };
  assertEquals(render("job_expiring", "worker", withCode), {
    title: "Job expires soon",
    body: "DW-2807 (Fix AC) expires soon. Send or check your quote before it closes.",
  });
  assertEquals(render("job_expiring", "worker", ctx)?.body, "Fix AC expires soon. Send or check your quote before it closes.");
  // the resident wording is exactly what it was before the worker reminder existed
  assertEquals(render("job_expiring", "resident", withCode), {
    title: "Your job expires soon",
    body: "No worker has taken Fix AC yet.",
  });
});

Deno.test("an expired job names its code for the worker when the notice has one; without it the wording is unchanged", () => {
  assertEquals(render("job_expired", "worker", ctx), { title: "Job expired", body: "Fix AC expired." });
  assertEquals(render("job_expired", "worker", { ...ctx, code: "DW-2807" })?.body, "DW-2807 (Fix AC) expired.");
});

Deno.test("an overdue visit is pushed to the worker only, with the job code and the agreed time in DHA's time zone (0098)", () => {
  // 05:00 UTC is 10:00 AM in Karachi (UTC+5)
  const overdue = { ...ctx, code: "DW-2807", start: "2026-12-05T05:00:00.000Z" };
  const out = render("job_overdue", "worker", overdue);
  assertEquals(out?.title, "Visit overdue");
  assertEquals(out?.body.includes("DW-2807 (Fix AC)"), true);
  assertEquals(out?.body.includes("10:00 AM"), true);
  assertEquals(out?.body.includes("tell DHA if you could not come"), true);
  assertEquals(render("job_overdue", "resident", overdue), null);
  // a missing or unreadable time still reads well
  assertEquals(render("job_overdue", "worker", { ...ctx, start: "not a date" })?.body.includes("an earlier time"), true);
  assertEquals(render("job_overdue", "worker", ctx)?.body.includes("an earlier time"), true);
});

Deno.test("complaint notices go to the worker only and never say who complained or what was said (0099)", () => {
  const secret = { ...ctx, message: "SECRET customer text" };
  for (const type of ["report_about_review", "report_about_closed"]) {
    const out = render(type, "worker", secret);
    assertEquals(out !== null, true);
    assertEquals(JSON.stringify(out).includes("SECRET"), false);
    assertEquals(JSON.stringify(out).includes("Ahmed"), false);
    assertEquals(render(type, "resident", secret), null);
  }
});

Deno.test("a declined cancellation carries the staff note, in both apps, and works without one", () => {
  for (const role of ["resident", "worker"] as const) {
    assertEquals(render("cancellation_declined", role, { ...ctx, message: "The worker is already on the way." }), {
      title: "Cancellation declined",
      body: "Your request to cancel Fix AC was declined. The worker is already on the way.",
    });
    assertEquals(render("cancellation_declined", role, ctx)?.body, "Your request to cancel Fix AC was declined.");
  }
  const long = render("cancellation_declined", "worker", { ...ctx, message: "x".repeat(400) })?.body ?? "";
  assertEquals(long.length < 220, true);
});

Deno.test("hq_visit_scheduled: the booked or moved visit time, in Karachi time, for both apps", () => {
  for (const role of ["resident", "worker"]) {
    assertEquals(
      render("hq_visit_scheduled", role, { ...ctx, start: "2026-12-10T05:30:00Z" }),
      {
        title: "Your DHA office visit is booked",
        body: "Please come to the DHA office on Thu, Dec 10, 10:30 AM.",
      },
    );
    assertEquals(
      render("hq_visit_scheduled", role, { ...ctx, start: "2026-12-10T05:30:00Z", moved: true })?.title,
      "Your DHA office visit was moved",
    );
    assertEquals(
      render("hq_visit_scheduled", role, { ...ctx, start: null })?.body,
      "Open the app to see the time of your visit.",
    );
  }
});
