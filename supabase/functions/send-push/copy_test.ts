import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { copyFor } from "./copy.ts";

Deno.test("payment_submitted copy interpolates the event name", () => {
  const c = copyFor("payment_submitted", "تمرين كرة قدم");
  assertEquals(c, {
    title: "طلب انضمام جديد 🎉",
    body: "وصلك طلب دفع جديد لـ تمرين كرة قدم. راجعه وأكّده 👍",
  });
});

Deno.test("payment_confirmed copy interpolates the event name", () => {
  const c = copyFor("payment_confirmed", "تمرين كرة قدم");
  assertEquals(c, {
    title: "قطتك وصلت 💵",
    body: "أكد المشرف قطتك لـ تمرين كرة قدم وأمورك طيبة",
  });
});

Deno.test("payment_rejected copy interpolates the event name", () => {
  const c = copyFor("payment_rejected", "تمرين كرة قدم");
  assertEquals(c, {
    title: "القطة ما وصلت",
    body: "المشرف ما استلم قطتك لـ تمرين كرة قدم. مكانك محفوظ، افتح التمرين لدفع القطة مجددًا.",
  });
});

Deno.test("event_reminder copy interpolates the event name", () => {
  const c = copyFor("event_reminder", "تمرين كرة قدم");
  assertEquals(c, {
    title: "تذكير بتمرينك ⏰",
    body: "لا تنسى تمرين كرة قدم القادم. نشوفك في الملعب🏃‍♂️",
  });
});

Deno.test("event_opened copy interpolates the event name", () => {
  const c = copyFor("event_opened", "تمرين الأربعاء");
  assertEquals(c, {
    title: "انفتح التسجيل ⚽",
    body: "انفتح التسجيل لتمرين تمرين الأربعاء. احجز مكانك.",
  });
});

Deno.test("event_invited copy interpolates the event name", () => {
  const c = copyFor("event_invited", "تمرين الخميس");
  assertEquals(c, {
    title: "جتك دعوة للتمرين ⚽",
    body: "دعاك المشرف لحضور تمرين الخميس، افتح التطبيق لتأكيد حضورك.",
  });
});

Deno.test("event_cancelled copy interpolates the event name", () => {
  const c = copyFor("event_cancelled", "تمرين الخميس");
  assertEquals(c, {
    title: "تمرين هذا الأسبوع متخطّى",
    body: "أُلغي تمرين الخميس. افتح التمرين لمعرفة السبب والتفاصيل.",
  });
});

Deno.test("payment_reminder copy interpolates the event name", () => {
  const c = copyFor("payment_reminder", "تمرين الخميس");
  assertEquals(c, {
    title: "تذكير بالقطة 💸",
    body: "المشرف يذكّرك بقطة تمرين الخميس. سدّدها قبل الموعد 🙏",
  });
});

Deno.test("registration_reminder copy interpolates the event name", () => {
  const c = copyFor("registration_reminder", "تمرين الخميس");
  assertEquals(c, {
    title: "باقي مكانك ⚽",
    body: "باقي ما سجّلت في تمرين الخميس، احجز مكانك قبل ما تكتمل المقاعد.",
  });
});

Deno.test("payment_declared copy interpolates the event name", () => {
  const c = copyFor("payment_declared", "تمرين كرة قدم");
  assertEquals(c, {
    title: "قطة بانتظار تأكيدك 💸",
    body: "لاعب يقول إنه حوّل قطة تمرين كرة قدم. راجعها وأكّدها 👍",
  });
});

Deno.test("waitlist_promoted copy does not need the event name", () => {
  const c = copyFor("waitlist_promoted", "تمرين الخميس");
  assertEquals(c, {
    title: "لاعب اعتذر، أنت في القائمة✨",
    body: "انضممت من قائمة الانتظار إلى القائمة الرئيسية. جهز عمرك 🏃‍♂️",
  });
});

Deno.test("waitlist_promoted_unpaid copy names the event and asks to pay", () => {
  const c = copyFor("waitlist_promoted_unpaid", "تمرين الخميس");
  assertEquals(c, {
    title: "لاعب اعتذر، أنت في القائمة✨",
    body: "انضممت إلى القائمة الرئيسية في تمرين الخميس. لا تنسَ تدفع القطة 💳",
  });
});

Deno.test("member_declined copy interpolates the event name", () => {
  const c = copyFor("member_declined", "تمرين الخميس");
  assertEquals(c, {
    title: "اعتذر لاعب 🏳️",
    body: "اعتذر أحد اللاعبين عن تمرين الخميس، افتح التمرين لمراجعة القائمة.",
  });
});

Deno.test("event_fill_25 copy interpolates the event name", () => {
  const c = copyFor("event_fill_25", "تمرين الخميس");
  assertEquals(c, {
    title: "التمرين بدأ يمتلئ ⚽",
    body: "ربع مقاعد تمرين الخميس انحجزت",
  });
});

Deno.test("event_fill_50 copy interpolates the event name", () => {
  const c = copyFor("event_fill_50", "تمرين الخميس");
  assertEquals(c, {
    title: "نص العدد اكتمل 🔥",
    body: "نص مقاعد تمرين الخميس انحجزت",
  });
});

Deno.test("event_fill_75 copy interpolates the event name", () => {
  const c = copyFor("event_fill_75", "تمرين الخميس");
  assertEquals(c, {
    title: "٣ أرباع المقاعد راحت ⏳",
    body: "تمرين الخميس قارب يكتمل. باقي ربع المقاعد.",
  });
});

Deno.test("event_full copy interpolates the event name", () => {
  const c = copyFor("event_full", "تمرين الخميس");
  assertEquals(c, {
    title: "اكتمل العدد 🎉",
    body: "امتلأت مقاعد تمرين الخميس",
  });
});

Deno.test("unknown type returns null", () => {
  assertEquals(copyFor("nope", "x"), null);
});

Deno.test("seat_available copy interpolates the event name", () => {
  const c = copyFor("seat_available", "تمرين الخميس");
  assertEquals(c, {
    title: "توفر مقعد الآن 🎟️",
    body: "توفر مقعد في تمرين الخميس. احجزه قبل ما يروح.",
  });
});

Deno.test("lineup_published copy interpolates the event name", () => {
  const c = copyFor("lineup_published", "تمرين الخميس");
  assertEquals(c, {
    title: "نزلت التشكيلة🔥",
    body: "ادخل التطبيق وشف فريقك ومركزك، واكتب خاطرتك عن التشكيلة",
  });
});

Deno.test("registration_reacted copy names the exercise", () => {
  assertEquals(copyFor("registration_reacted", "تمرين الخميس"), {
    title: "تفاعلوا مع تسجيلك 👏",
    body: "وصلك تفاعل على تسجيلك في تمرين الخميس",
  });
});

Deno.test("lineup thought copy names the exercise and has no em dash", () => {
  assertEquals(copyFor("lineup_thought_reacted", "تمرين الخميس"), {
    title: "تفاعلوا مع خاطرتك 🔥",
    body: "وصلك تفاعل على خاطرتك في تشكيلة تمرين الخميس",
  });
  assertEquals(copyFor("lineup_thought_replied", "تمرين الخميس"), {
    title: "رد على خاطرتك 💬",
    body: "وصلك رد على خاطرتك في تشكيلة تمرين الخميس",
  });
});

Deno.test("payment_paid copy interpolates the event name", () => {
  const c = copyFor("payment_paid", "تمرين كرة قدم");
  assertEquals(c, {
    title: "وصلت قطة بالبطاقة 💳",
    body: "لاعب دفع قطة تمرين كرة قدم بالبطاقة وتأكد مقعده تلقائيًا.",
  });
});
Deno.test("refund_issued copy interpolates the event name", () => {
  const c = copyFor("refund_issued", "تمرين كرة قدم");
  assertEquals(c, {
    title: "رجعت لك قطتك 💳",
    body: "استرجعنا قطة تمرين كرة قدم إلى بطاقتك. تصل خلال أيام قليلة حسب بنكك.",
  });
});

Deno.test("refund_failed copy tells ops which workout to look at", () => {
  assertEquals(copyFor("refund_failed", "تمرين كرة قدم"), {
    title: "استرداد متعثر",
    body: "تعذّر إرجاع قطة تمرين كرة قدم لأحد اللاعبين. راجع لوحة MyFatoorah.",
  });
});

Deno.test("payment_problem copy tells ops which workout to check", () => {
  assertEquals(copyFor("payment_problem", "تمرين كرة قدم"), {
    title: "دفعة تحتاج مراجعة",
    body: "وصل مبلغ لـ تمرين كرة قدم يحتاج مراجعة. راجع لوحة MyFatoorah.",
  });
});

Deno.test("member_registered alone names the player", () => {
  assertEquals(
    copyFor("member_registered", "تمرين الخميس", { actorName: "فهد", guestCount: 0 }),
    { title: "تسجيل جديد ⚽", body: "فهد سجّل في تمرين الخميس" },
  );
});

Deno.test("member_registered with guests counts them in Arabic", () => {
  const body = (n: number) =>
    copyFor("member_registered", "تمرين الخميس", { actorName: "فهد", guestCount: n })!.body;
  assertEquals(body(1), "فهد سجّل ومعه ضيف في تمرين الخميس");
  assertEquals(body(2), "فهد سجّل ومعه ضيفين في تمرين الخميس");
  assertEquals(body(3), "فهد سجّل ومعه ٣ ضيوف في تمرين الخميس");
  assertEquals(body(10), "فهد سجّل ومعه ١٠ ضيوف في تمرين الخميس");
  assertEquals(body(11), "فهد سجّل ومعه ١١ ضيف في تمرين الخميس");
});

Deno.test("member_added_guests reads as guests only", () => {
  assertEquals(
    copyFor("member_added_guests", "تمرين الخميس", { actorName: "فهد", guestCount: 2 }),
    { title: "تسجيل جديد ⚽", body: "فهد سجّل ضيفين في تمرين الخميس" },
  );
});

Deno.test("a crossed milestone is appended to the registration", () => {
  const body = (pct: number) =>
    copyFor("member_registered", "تمرين الخميس", {
      actorName: "فهد",
      guestCount: 0,
      fillPct: pct,
    })!.body;
  assertEquals(body(25), "فهد سجّل في تمرين الخميس. ربع المقاعد انحجزت");
  assertEquals(body(50), "فهد سجّل في تمرين الخميس. نص المقاعد انحجزت 🔥");
  assertEquals(body(75), "فهد سجّل في تمرين الخميس. باقي ربع المقاعد ⏳");
  assertEquals(body(100), "فهد سجّل في تمرين الخميس واكتمل العدد 🎉");
});

Deno.test("a missing name falls back to لاعب", () => {
  for (const actorName of [null, undefined, "", "   "]) {
    assertEquals(
      copyFor("member_registered", "تمرين الخميس", { actorName, guestCount: 0 })!.body,
      "لاعب سجّل في تمرين الخميس",
    );
  }
});

Deno.test("existing types ignore the details argument", () => {
  assertEquals(
    copyFor("event_fill_50", "تمرين الخميس", { actorName: "فهد", fillPct: 50 }),
    copyFor("event_fill_50", "تمرين الخميس"),
  );
});

Deno.test("registration copy has no em dash", () => {
  const all = [
    copyFor("member_registered", "x", { actorName: "فهد", guestCount: 3, fillPct: 75 })!,
    copyFor("member_added_guests", "x", { actorName: "فهد", guestCount: 12, fillPct: 100 })!,
    // The reserve, reopened-seat and group-join kinds, named and unnamed.
    ...[
      "member_waitlisted",
      "waitlist_left",
      "seat_reopened",
      "workspace_join_requested",
      "workspace_join_accepted",
    ].flatMap((type) => [
      copyFor(type, "x", { actorName: "فهد", workspaceName: "شباب الخميس" })!,
      copyFor(type, "x")!,
    ]),
  ];
  for (const c of all) {
    assertEquals(c.title.includes("—") || c.body.includes("—"), false);
  }
});

Deno.test("member_waitlisted names the player who took a reserve place", () => {
  assertEquals(
    copyFor("member_waitlisted", "تمرين الخميس", { actorName: "فهد" }),
    { title: "احتياط جديد 🕒", body: "فهد سجّل احتياط في تمرين الخميس" },
  );
});

Deno.test("waitlist_left names the player and says it was the reserve", () => {
  assertEquals(
    copyFor("waitlist_left", "تمرين الخميس", { actorName: "فهد" }),
    { title: "اعتذار من الاحتياط", body: "فهد اعتذر عن تمرين الخميس، وكان في الاحتياط." },
  );
});

Deno.test("the reserve kinds fall back to لاعب without a name", () => {
  for (const actorName of [null, undefined, "", "   "]) {
    assertEquals(
      copyFor("member_waitlisted", "تمرين الخميس", { actorName })!.body,
      "لاعب سجّل احتياط في تمرين الخميس",
    );
    assertEquals(
      copyFor("waitlist_left", "تمرين الخميس", { actorName })!.body,
      "لاعب اعتذر عن تمرين الخميس، وكان في الاحتياط.",
    );
  }
});

Deno.test("seat_reopened is one fixed sentence: no name and no count", () => {
  const fixed = {
    title: "باقي مكان 🎟️",
    body: "لاعب اعتذر عن تمرين الخميس، وباقي مكان. الحق عليه.",
  };
  assertEquals(copyFor("seat_reopened", "تمرين الخميس"), fixed);
  // Whatever the row carries, the group reads the same words.
  assertEquals(
    copyFor("seat_reopened", "تمرين الخميس", { actorName: "فهد", guestCount: 2, fillPct: 100 }),
    fixed,
  );
  const c = copyFor("seat_reopened", "تمرين", { actorName: "فهد", guestCount: 2 })!;
  assertEquals(/[0-9٠-٩]/.test(c.title + c.body), false);
  assertEquals((c.title + c.body).includes("فهد"), false);
});

Deno.test("workspace_join_requested names who asked and the group", () => {
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "فهد", workspaceName: "شباب الخميس" }),
    { title: "طلب انضمام 🙋", body: "فهد يبغى ينضم لـ شباب الخميس. ادخل ورد عليه." },
  );
});

Deno.test("workspace_join_requested reads the same with or without an exercise", () => {
  // event_id is only where the tap lands; the wording is about the group.
  const details = { actorName: "فهد", workspaceName: "شباب الخميس" };
  assertEquals(
    copyFor("workspace_join_requested", "تمرين الخميس", details),
    copyFor("workspace_join_requested", "", details),
  );
});

Deno.test("workspace_join_requested falls back for a missing name or group", () => {
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "  ", workspaceName: "شباب الخميس" })!.body,
    "لاعب جديد يبغى ينضم لـ شباب الخميس. ادخل ورد عليه.",
  );
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "فهد", workspaceName: null })!.body,
    "فهد يبغى ينضم لمجموعتك. ادخل ورد عليه.",
  );
  assertEquals(
    copyFor("workspace_join_requested", "")!.body,
    "لاعب جديد يبغى ينضم لمجموعتك. ادخل ورد عليه.",
  );
});

Deno.test("workspace_join_accepted welcomes the requester into the group", () => {
  assertEquals(
    copyFor("workspace_join_accepted", "تمرين الخميس", {
      actorName: "نايف",
      workspaceName: "شباب الخميس",
    }),
    { title: "حيّاك معنا 🎉", body: "قُبل طلبك في شباب الخميس. سجّل في التمرين الجاي." },
  );
  assertEquals(
    copyFor("workspace_join_accepted", "", { workspaceName: "  " })!.body,
    "قُبل طلبك في المجموعة. سجّل في التمرين الجاي.",
  );
});

Deno.test("added_to_event names the organizer and the event", () => {
  const c = copyFor("added_to_event", "تمرين الخميس", { actorName: "نايف" });
  assertEquals(c, { title: "دعوة جديدة ⚽", body: "نايف أضافك إلى «تمرين الخميس». سجّل مكانك 👍" });
});

Deno.test("added_to_event falls back when the organizer has no name", () => {
  const c = copyFor("added_to_event", "تمرين الخميس", { actorName: "  " });
  assertEquals(c?.body, "المشرف أضافك إلى «تمرين الخميس». سجّل مكانك 👍");
});

Deno.test("match award notifications cover nomination, secret voting and results", () => {
  assertEquals(copyFor("match_award_nominate", "الخميس"), {
    title: "من كان نجمها؟ 🏆", body: "انتهى الخميس. رشّح ثلاثة لاعبين لرجل المباراة وخلّ الفريق يختار.",
  });
  assertEquals(copyFor("match_award_vote", "الخميس"), {
    title: "صوّت لرجل المباراة 🏆", body: "وصلت ترشيحات الخميس. اختر نجمك؛ صوتك سرّي والتصويت مفتوح ساعة واحدة.",
  });
  assertEquals(copyFor("match_award_result", "الخميس"), {
    title: "رجل المباراة انكشف 🏆", body: "انتهى تصويت الخميس. افتح وشوف مين طلع.",
  });
  assertEquals(copyFor("match_award_won", "الخميس"), {
    title: "أنت رجل المباراة 🏆", body: "اختارك الفريق نجم الخميس. افتح وشوف بطاقتك.",
  });
  assertEquals(copyFor("match_award_cheered", "الخميس"), {
    title: "الفريق يهنّيك 👏", body: "وصلتك تهاني على رجل المباراة في الخميس.",
  });
});

Deno.test("rating_momentum names the player and the group, never a rater", () => {
  assertEquals(
    copyFor("rating_momentum", "تمرين الأربعاء", { actorName: "فهد", workspaceName: "شباب الخميس" }),
    {
      title: "فهد عليه زخم تقييمات 🔥",
      body: "الشباب في شباب الخميس قاعدين يقيّمونه اليوم. وش تقييمك أنت؟",
    },
  );
});

Deno.test("rating_momentum falls back for a missing name or group", () => {
  assertEquals(
    copyFor("rating_momentum", "", { actorName: "  ", workspaceName: null }),
    { title: "لاعب عليه زخم تقييمات 🔥", body: "الشباب قاعدين يقيّمونه اليوم. وش تقييمك أنت؟" },
  );
});

Deno.test("match_award_rerate asks the group to revisit the winner's rating", () => {
  assertEquals(
    copyFor("match_award_rerate", "نهائي الأحد", { actorName: "فهد" }),
    {
      title: "فهد رجل المباراة 🏆",
      body: "بعد المستوى اللي قدّمه في نهائي الأحد، ودّك تغيّر تقييمه؟",
    },
  );
  assertEquals(
    copyFor("match_award_rerate", "", { actorName: null }),
    { title: "لاعب رجل المباراة 🏆", body: "بعد المستوى اللي قدّمه، ودّك تغيّر تقييمه؟" },
  );
});

Deno.test("rating_reminder nudges a quiet rater toward his group", () => {
  assertEquals(
    copyFor("rating_reminder", "تمرين الأربعاء", { workspaceName: "شباب الخميس" }),
    {
      title: "من زمان ما قيّمت ⭐",
      body: "ودّك تاخذ لفّة على الشباب في شباب الخميس؟ تقييمك يفرق معهم.",
    },
  );
  assertEquals(
    copyFor("rating_reminder", "")!.body,
    "ودّك تاخذ لفّة على الشباب؟ تقييمك يفرق معهم.",
  );
});

Deno.test("the rating pushes carry no em dash and no «تم»", () => {
  const details = { actorName: "فهد", workspaceName: "شباب الخميس" };
  for (const type of ["rating_momentum", "match_award_rerate", "rating_reminder"]) {
    const c = copyFor(type, "نهائي الأحد", details)!;
    for (const text of [c.title, c.body]) {
      assertEquals(text.includes("—"), false, `${type}: ${text}`);
      assertEquals(/(^|\s)تم(\s|$)/.test(text), false, `${type}: ${text}`);
    }
  }
});

// 20261217100000: the four roster pushes Faris's PR left out.

Deno.test("member_declined names the member and who took the seat", () => {
  const plain = copyFor("member_declined", "تمرين الخميس", { actorName: "أحمد" });
  assertEquals(plain?.body, "أحمد اعتذر عن تمرين الخميس.");
  const swapped = copyFor("member_declined", "تمرين الخميس", {
    actorName: "أحمد",
    subjectName: "سالم",
  });
  assertEquals(swapped?.body, "أحمد اعتذر عن تمرين الخميس، ودخل مكانه سالم من الاحتياط.");
});

Deno.test("member_declined without an actor keeps the old wording", () => {
  const c = copyFor("member_declined", "تمرين الخميس", {});
  assertEquals(c?.body, "اعتذر أحد اللاعبين عن تمرين الخميس، افتح التمرين لمراجعة القائمة.");
});

Deno.test("seat_refilled says who left and who came in", () => {
  const c = copyFor("seat_refilled", "تمرين الخميس", { actorName: "أحمد", subjectName: "سالم" });
  assertEquals(c?.title, "تغيير في القائمة 🔁");
  assertEquals(c?.body, "أحمد اعتذر عن تمرين الخميس، ودخل مكانه سالم من الاحتياط.");
});

Deno.test("member_joined_workspace names the player and the group", () => {
  const c = copyFor("member_joined_workspace", "", { actorName: "فهد", workspaceName: "شباب الحي" });
  assertEquals(c?.title, "عضو جديد 👋");
  assertEquals(c?.body, "فهد انضم إلى شباب الحي.");
  const noGroup = copyFor("member_joined_workspace", "", { actorName: "فهد" });
  assertEquals(noGroup?.body, "فهد انضم إلى مجموعتك.");
});
