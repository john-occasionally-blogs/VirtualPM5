//
//  VirtualPM5.swift
//  SemperClock
//
//  SC-7nqt.1 P1b — a byte-faithful REACTIVE virtual PM5 for the simulator.
//
//  Lives behind the real Concept2Manager transport seam: it consumes the app's
//  actual CSAFE command frames (delivered chunked through sendCSAFE, reassembled
//  here exactly like PM firmware) and answers with byte-exact CSAFE responses and
//  synthesized CE060031/CE060032/FTMS-0x2AD1/CE060039 notification streams that the
//  app's REAL parsers decode — so the fresh-piece gate, terminate handshake, retry
//  chain, pm5SaysDone accelerants, and the 0x0039 accept-gate all run in the sim.
//
//  CALIBRATION PROVENANCE: raw captures from a single real PM5 (drag ~122-124), 2026-07-11/15/16
//  (see .claude/pm5-emulator/: design.md v2, pm5-csafe-catalog.md, pm5-piece-250m.jsonl,
//  pm5-rirt-lifecycle.md). Load-bearing captured truths encoded here:
//  - 2Hz per-characteristic cadence in EVERY phase (work, armed idle, logged park);
//    FTMS as a 1Hz MoreData pair (flags 0x0AFF 19B then 0x0100 10B, perMin always 0xFF).
//  - CSAFE toggle rule: the frame-toggle bit flips ONLY on accepted commands; rejects
//    repeat the last toggle (this is what makes consecutive GoFinished/GoIdle rejects
//    byte-identical so the app's whole-frame duplicate dropper swallows them — 10/10
//    captured occurrences).
//  - GoFinished is rejected unless CSAFE slave state is inUse (17/17 captured rejects).
//  - Counter resets: distance-program accept and TERMINATE-from-logged zero the
//    counters (each after a 1-3 frame stale window of the old values); terminate from
//    waitToBegin does NOT zero (single 0x0B flash frame); JustRow resets at entry.
//  - Distance pieces freeze distance EXACTLY at target; workoutEnd (0x0A) lasts 3-4
//    frames; 0x0039 lands ~1.5-2s after end, one frame before workoutLogged (0x0C),
//    which parks forever at 2Hz keeping the piece's workoutType.
//  - 0x0039 HR truth: byte 11 carries a real ending HR when a strap feeds the erg;
//    avg/min/max bytes 12-14 are ALWAYS 0x00 on this erg. Log stamps ADVANCE per
//    piece (fixed epoch date + a running virtual wall clock) so consecutive pieces
//    never collide in the app's revision/duplicate/merge logic.
//
//  P1b scope: single DISTANCE pieces (0x76 sub-500m + public SETHORIZONTAL ≥500m),
//  Just Row (reset-at-entry, no end/no summary), TERMINATE, GoIdle/GoFinished/
//  GETSTATUS grammar, stop/resume script events.
//
//  P2 TIME/CAL axes (SC-7nqt.9/.10), calibrated against the raw captures:
//  - TIME (0x05, LOG15:16046+): a TIME program NEVER resets the counters (the
//    armed zeros in the raw log belong to the preceding terminate-from-logged —
//    the reason Concept2Manager's .singleTime path skips the fresh-piece gate,
//    SC-wmoo.1 c2). Elapsed freezes EXACTLY at target; intervalType byte 0x00;
//    totalWorkDistance bytes broadcast 0 for the whole piece; 0x0039 byte[17]=0x05.
//  - CAL (0x0A, LOG11:129316+): resets like distance; intervalType byte 0xFF;
//    duration = raw cals, type 0x40; energy frozen at end so the FTMS-B total
//    floors to target-1 (the SC-zjrh wire artifact the app's >=target-1 guard
//    exists for); no calorie count exists in 0x0039 (erg-truth cal rides 0x003A,
//    still unemitted). 0x0039 byte[17]=0x0A.
//  - Programming during an ACTIVE piece (.rowing + the workoutEnd walk) is
//    REJECTED in BOTH dialects — captured F1 99; the capture was itself a public
//    0x87 re-program. TERMINATE mid-row really terminates (uncaptured corner,
//    modeled so the app's TERMINATE→program recovery grammar still works against
//    a virtual athlete who never stops pulling MID-PIECE; between pieces the
//    default athlete re-mounts startDelay after any arm, and
//    -VirtualPM5StepOffSeconds holds them off the erg — SemperClock-n8e4).
//  P2 native intervals (SC-7nqt.11, FIXEDDIST_INTERVAL 0x07): each work interval resets
//  elapsed+distance at its start (log16); byte-8 walks 0x05 work → 0x09 work→rest → 0x03 rest
//  — the 0x05→0x09→0x03 SEQUENCE is CONFIRMED by the 2026-07-20 capture (SC-7nqt.5); only the
//  0x09 frame BODY is still modeled; byte-7 intervalType is 0x01 work / 0x02 rest;
//  totalWorkDistance[11:13] rides the MONOTONIC cumulative across rounds (250→518→771). The
//  erg IGNORES INTERVALCOUNT and runs UNBOUNDED (captured zombie 4th interval); the DEFAULT
//  models a count-honoring self-terminate into one 0x0039 (byte[17]=0x07 — CONFIRMED by the
//  clean capture; the lone "0x03 zombie" summary was itself a post-terminate artifact), while
//  -VirtualPM5IntervalUnbounded (SC-7nqt.12) reproduces the real zombie-past-count run that
//  ends on TERMINATE. The interval summary carries CLEAN rounds×workMeters distance + WORK-only
//  elapsed (SC-fadm). 0x003A + 0x0033 are now EMITTED (SC-fadm); the recovery-HR revision
//  remains deferred (loud 🧪 VPM5 lines + SC-7nqt.5 gate).
//
//  P2 race knobs (SC-7nqt.2, all DEFAULT OFF — bit-identical when absent):
//  -VirtualPM5SummaryDelay <s>  hold the 0x0039 N seconds past workoutLogged
//                               (SC-fnka/SC-lv7o/SC-q77u post-save races)
//  -VirtualPM5SummaryNeverArrives  (SC-7xs4/SC-k4vu) the piece is LOGGED on the erg but
//                               NEITHER its 0x0039 NOR its paired 0x003A is ever delivered.
//                               The delay knob can only make a summary LATE; this is the
//                               branch where it never comes, so a consumer that marks its
//                               hero "provisional until the official number lands" can be
//                               SEEN keeping that marking forever. Composes with the delay
//                               (held, then dropped at the end of the hold).
//  -VirtualPM5AdditionalSummaryNeverArrives  (SC-7xs4) narrower: the 0x0039 lands, ONLY the
//                               paired 0x003A is lost — an official record that looks
//                               complete while exactly splitCount/averageWatts/calories/
//                               totalRestTime are missing, the field shape SC-7xs4 recorded.
//  -VirtualPM5InitialOdometer <m>  boot with leftover meters; stale until a
//                               program's zeros land (SC-9i07/SC-wmoo.1/SC-bca1)
//  -VirtualPM5CooldownPiece <m> athlete keys a manual piece after the app piece
//                               logs → SECOND legitimate 0x0039 (SC-0bjb)
//  -VirtualPM5PreArmRace        SC-9ir8 regression-lock scenario: defaults pace=62/
//                               startDelay=2 (explicit knobs win) and pairs with the
//                               SemperClockApp harness EMOM seed — see the PASS-grep
//                               contract on that harness block
//  -VirtualPM5Script '…,menu@<t>'  (SemperClock-2hpb; MODEL, no capture behind this knob) the
//                               athlete presses Menu/Back on the keypad at piece second t: the
//                               piece is gone with NO 0x0039, the slave state goes manual and
//                               the erg reports a plain Just Row. Once per session. t <= 0, a t
//                               that can never fire, or a second press REFUSES.
//  -VirtualPM5Script '…,end@<t>'  (SemperClock-b7987; MODEL, no capture behind this knob) the erg
//                               ends the running distance or calorie piece at piece second t,
//                               with the normal walk and a 0x0039 carrying the PARTIAL distance.
//                               t <= 0, a t that can never fire, or a second event REFUSES; a piece
//                               that ends first prints NOT FIRED.
//  -VirtualPM5Script '…,lose@<s>'  (SemperClock-q9jho; MODEL of an END STATE, not of a mechanism) an armed piece
//                               that has sat unstarted for <s> s is silently gone: the erg falls back to a plain armed
//                               Just Row (0 m, type 0x01, waitToBegin) with no ACK and no 0x0039 — what tether-b846/b888
//                               show after a lost program, and what a real 2026-11-19 RFT round 2 ran (0x0039 type 1).
//                               Once per session: a piece the athlete starts within <s> is never touched, so with the
//                               floor between rows the FIRST long-armed piece (round 2) loses it. t <= 0 or a second
//                               lose@ REFUSES.
//  -VirtualPM5IgnoreProgramNumber <n>  (SemperClock-gx4fl) the n-th program since the app started (1...50) is ACKed but
//                               NOT armed, and the clear just before it is lost: the counters keep the piece before it. The same failure as StuckWorkoutRow,
//                               at a chosen place, for a second row in one workout. Every program's number is printed.
//                               A bad value, or StuckWorkoutRow beside it, REFUSES: the option stays off.
//  -VirtualPM5Script '…,disconnect@<t>:<after>'  (SC-7nqt.2.4) mid-workout BLE drop at
//                               piece-second <t>, auto-reconnect <after>s later (default 8).
//                               The firmware phase survives the gap so the erg keeps its
//                               running piece; the app's reconnect re-program is refused
//                               (piece active, F1 99) then it recovers onto the live stream
//                               — SC-eqzh reconnect half / SC-dxsm analog.
//  -VirtualPM5InitialState 'inProgress:<t>m@<c>m'  (SC-7nqt.2.4) boot ALREADY mid-piece
//                               (rowing <c>/<t> m the app never armed) — cold adoption.
//  -VirtualPM5StuckWorkoutRow   (SC-o1ur) the first N program frames (default 1, override
//                               -VirtualPM5StuckWorkoutRowIgnore <n>) are ACKed but NOT armed —
//                               counters untouched, no fresh <50m frame ever lands, so the
//                               consumer's fresh-piece gate reaches its timeout and must run its
//                               recovery. Reproduces the 2026-08-04 real-firmware wedge and
//                               defeats this emulator's instant-reset blindspot. While on,
//                               GoFinished from a LIVE piece is also accepted — a MODEL choice
//                               the device contradicts: a real PM5 mid-piece REJECTED
//                               GoFinished (F1 19 19, 2026-08-14 tether :1229; SemperClock-zm5vr).
//  -VirtualPM5DirtyOdometer <m> (SC-o1ur attempt 6) boot as a LINGERING UN-TERMINATED Just Row:
//                               phase workoutRow, workoutType 0x01, odometer already at <m>,
//                               athlete stepped off (distance FROZEN, piece clock ticking — the
//                               b888 pre-arm signature). The erg is dirty for a reason the app
//                               CANNOT know from its own bookkeeping, so a proxy-flag un-park
//                               will not fire. While lingering: typed programs are ACKed and
//                               INSTALLED (0x0031 type flips) but the odometer is NOT zeroed and
//                               the phase stays workoutRow (b888 L1847 — no fresh sub-50m frame
//                               ever lands); TERMINATE is ACKed and IGNORED (2026-08-04 tether
//                               truth — a bare-TERMINATE fix cannot pass this knob); GoFinished
//                               ENDS the linger — the OPTIMISTIC branch, which the device did
//                               NOT show: on 2026-08-14 a real PM5 lingering mid-piece REJECTED
//                               GoFinished and was cleared by GoIdle → TERMINATE → settled at
//                               waitToBegin → a clean next arm, 2 of 2 walks (tether :1214-:1330,
//                               :20497-:20583; SemperClock-zm5vr). After it the erg behaves
//                               normally. -VirtualPM5DirtyOdometerRejectGoFinished is the
//                               device-faithful 0x86; no knob yet models the GoIdle escape. Distinct from -VirtualPM5InitialOdometer (idle stale
//                               counters, programs land normally) and -VirtualPM5LingerJustRow
//                               (the APP programs the Just Row itself → exercises only the
//                               proxy-flag path b888 proved insufficient).
//  -VirtualPM5HRHoldSeconds <s>  (SemperClock-mwqp2, DEVICE-CONFIRMED 2026-08-27) a
//                               PM5-relayed strap drop is a FLAT LINE, not silence: the erg
//                               REPEATS the last HR value at full cadence (measured 123 bpm x
//                               45.5s, 114 identical samples, 0.81s gaps). NOT a gap knob — a
//                               gap models ABSENCE, this models PRESENCE OF A LIE, and any
//                               detector keyed on silence / last-sample-age / sample-count
//                               reads healthy straight through it. Window starts at
//                               -VirtualPM5HRHoldAt <s> of ROWING time (default 30).
//  -VirtualPM5HRGapSeconds <a-b> (SemperClock-5d22; MODEL, no capture behind it) one window of
//                               ABSENCE on the strap relay: from a to b seconds of SESSION time
//                               (`totalTicks` x 0.5 s, NOT piece time: a per-piece clock re-arms each
//                               interval, measured on the hold knob, one event across boundaries) the live
//                               HR reads as no belt, 0x0032[6] = 0xFF and FTMS[16] = 0x00. The
//                               stream's timing, the ramp and 0x0039[11] do not change. A bad
//                               window REFUSES: needs 0 <= a < b <= 3600. The sibling of
//                               -VirtualPM5HRHoldSeconds, which models the captured flat line.
//  -VirtualPM5EraseProgramOnTeardown  (SemperClock-knzv; the behaviour is device-confirmed in SC-oi60,
//                               the state order is from its notes, the 2 s length a MODEL of 2.0-2.5 s)
//                               a TERMINATE from a parked piece walks terminate → rearm → waitToBegin,
//                               and a program landing in the walk is ACKed offline, flips 0x0031 byte 6,
//                               and is erased to Just Row. REFUSES beside -VirtualPM5OfflineACKWhileRowing.
//  -VirtualPM5TerminateEchoesLoggedPark  (SemperClock-q9jho; CAPTURED: 13/13 real-PM5 tether frames) rides ON
//                               -VirtualPM5EraseProgramOnTeardown: the FIRST 0x0031 after a TERMINATE from the logged park
//                               still reports the park (state 0x0C, the previous piece's distance and type) before the
//                               walk's states. A consumer that releases a held program on workoutLogged sends it into
//                               the walk. Without the erase knob it REFUSES (echo off).
//  -VirtualPM5DirtyOdometerRejectGoFinished  (SC-o1ur review) rides ON TOP of
//                               -VirtualPM5DirtyOdometer: while the linger holds workoutRow,
//                               GoFinished is REJECTED (proper CSAFE reject status, linger
//                               unchanged) — the PESSIMISTIC branch of the standing
//                               0x86-from-workoutRow device-day unknown (all 17 captured
//                               accepted 0x86s were inUse-parked). Under it the un-park walk
//                               must degrade LOUDLY (ceiling send → gate refusal → the
//                               ARM-ODOMETER DIRTY oracle), never let a retry chain land a
//                               program mid-teardown. No effect without -VirtualPM5DirtyOdometer.
//  -VirtualPM5IgnoreTerminateAtWorkoutRow  (SC-lnp1 review) the PESSIMISTIC state-command model
//                               at ANY live piece (no boot-time linger needed — bites e.g. the
//                               SC-lnp1 residual Just Row at the interval buzzer): bare TERMINATE
//                               is ACKed and IGNORED (2026-08-04 tether truth — a bare-TERMINATE
//                               park cannot pass this knob); GoFinished is REJECTED (F1 19 19,
//                               DEVICE-CONFIRMED 2026-08-14); GoIdle IS honored (DEVICE-CONFIRMED
//                               2026-08-14) — it ends-and-parks the piece frozen (0x0C, no
//                               0x0039), after which TERMINATE zeroes via the captured
//                               terminate-from-logged walk and the erg settles to waitToBegin.
//                               The proven escape is exactly the GoIdle → TERMINATE cadence.
//  -VirtualPM5OfflineACKWhileRowing  (SC-0wi8) a program frame landing on a LIVE piece is ACKed
//                               .ok with slaveState=OFFLINE (not the captured F1 99 reject) and
//                               the definition is binned; the erg then WEDGES — distance frozen,
//                               piece clock still ticking, FTMS pace forced out of the consumer's
//                               60..600 window, and GoFinished/GoIdle/TERMINATE reduced to
//                               ACKed no-ops. Reaches the offline-ACK branch (SC-oi60) that the
//                               mid-piece reject makes unreachable in sim, and reproduces the
//                               live pace/500m FREEZE on the source device. NOT a disconnect.
//  -VirtualPM5RowDuringRest     (SC-2rqd) the athlete KEEPS STROKING through rest windows instead
//                               of stepping off between pieces: after a brief glide-down
//                               (-VirtualPM5RowDuringRestQuiet <s>, default 3), the 0x0032
//                               stroke-rate byte goes nonzero while the erg is parked/idle/armed
//                               (the un-armed flywheel signal SC-eye8's early-rowing detector
//                               keys on — structurally unreachable in sim before this knob), and
//                               a program landing mid-stroke flywheel-starts IMMEDIATELY (no
//                               startDelay wind-up) so the armed piece banks real 0x0031 meters
//                               during the remaining rest — the SC-qq4w banking shape and the
//                               A-side of SC-lnp1's counting gate. The parked 0x0031 counters
//                               stay FROZEN (captured logged-park truth; on real hardware a
//                               parked results screen does not accrue meters), and the parked
//                               workoutState stays 0x0C — whether real firmware instead spawns a
//                               Just Row when you pull on a parked erg is hardware-UNPROVEN (ERG
//                               DAY item); this models the OPTIMISTIC branch where the arm still
//                               lands cleanly. Quiet=0 models a literally-never-stops athlete
//                               (defeats the detector's quiet-tick gate BY DESIGN — proves the
//                               gate); quiet under ~2s risks the app's 1Hz rest sampler missing
//                               the quiet window entirely.
//  -VirtualPM5FirstFrameDelaySeconds <s> (SemperClock-3ylom rig, 2026-12-11) after each program accept
//                               the erg sends NO telemetry notify (0x0031/32/33/35, FTMS) for <s> s;
//                               CSAFE and 0x0039 still flow. Models the real PM5's 5-10 s re-arm
//                               (device 2026-07-25). 0 < s <= 10, else REFUSED (hold off). Default off.
//  -VirtualPM5StepOffSeconds <s> (SemperClock-n8e4, owner ruling 2026-10-10) after each piece ENDS the
//                               athlete STEPS OFF the erg for <s> seconds (the round's other
//                               movements) and an armed piece waits for them: flywheel start =
//                               max(arm + startDelay, piece end + <s>). Without it the default
//                               athlete re-mounts startDelay after ANY arm, so a mixed round
//                               (row -> floor -> row) whose app arms the next piece during the
//                               floor leg rowed that piece through the floor. 0 < s <= 600; the
//                               first piece is never held; refused beside -VirtualPM5RowDuringRest.
//  -VirtualPM5SpindownResidual <m>  (SC-qv39) the ERG DAY 2026-08-14 spindown-residual truth
//                               (2-up RFT RowCal, build 994: re-arm during flywheel spindown →
//                               ARM-ODOMETER DIRTY d=19.8, piece armed ONTO the residual). After
//                               the FIRST piece ends, the still-spinning flywheel keeps <m>
//                               meters of residual motion: teardown zeros RE-ACCRUE to <m>
//                               (wire-continuous idle counter), and the NEXT resetting-native
//                               install (distance/cal/interval) is accepted with the counter
//                               PRE-LOADED at <m> — NO counter reset ever follows (distinct from
//                               -VirtualPM5DirtyOdometer, whose boot-linger routes all self-heal:
//                               GoFinished ends the linger → armed zeros, or the reset-watch
//                               corrects). The 0x0031 stream climbs FROM the residual and the
//                               erg's own WORKOUTEND fires at counter=target, so the piece
//                               "completes" having done target−<m> real work. ONE-SHOT: consumed
//                               at that arm; every later arm is CLEAN (the device night's next
//                               arm was CLEAN). Frames are capture-shaped throughout — the app
//                               can detect it ONLY via the SC-o1ur ARM-ODOMETER audit. Keep
//                               <m> under the 50m fresh-frame ceiling for the gate-release shape
//                               (device truth 19.8); ≥50 exercises the gate-timeout branch
//                               instead. 0 = OFF, bit-identical.
//  -VirtualPM5ParkedOdometerUntilStroke  (SC-6qh6) DEVICE 2026-08-16 (real PM5, 4x500m/60s): a
//                               freshly-armed piece parked at waitToBegin keeps REPORTING the
//                               PREVIOUS piece's odometer — only a stroke moves the counter. The
//                               emulator zeroes at install, so a stationary armed erg has always
//                               looked "fresh" here and no consumer gate could ever time out on a
//                               correctly-armed erg. With this on, the armed (waitToBegin) window
//                               reports the ended piece's distance on the wire and the new piece's
//                               zeros appear only at flywheel start. Assert: the arm completes
//                               with NO recovery walk (no "Fresh-piece gate timed out — … recovery
//                               walk"), and the eventual first accepted 0x0031 reads ARM-ODOMETER
//                               CLEAN. OFF = bit-identical.
//
//  Observability: every state transition, command, and piece-official emits a
//  "🧪 VPM5" stdout line (grep the token VPM5 in the runtime log).
//

import Foundation
import CoreBluetooth

public final class VirtualPM5 {

    // MARK: - Characteristic UUIDs (mirrors Concept2Manager's constants)
    public static let generalStatusUUID = CBUUID(string: "CE060031-43E5-11E4-916C-0800200C9A66")
    public static let additionalStatus1UUID = CBUUID(string: "CE060032-43E5-11E4-916C-0800200C9A66")
    public static let csafeRxUUID = CBUUID(string: "CE060022-43E5-11E4-916C-0800200C9A66")
    public static let endSummaryUUID = CBUUID(string: "CE060039-43E5-11E4-916C-0800200C9A66")
    public static let ftmsRowerDataUUID = CBUUID(string: "2AD1")
    /// SC-us0r: per-stroke data (0x0035). The app's ONLY stroke-count source.
    public static let strokeDataUUID = CBUUID(string: "CE060035-43E5-11E4-916C-0800200C9A66")
    public static let additionalStatus2UUID = CBUUID(string: "CE060033-43E5-11E4-916C-0800200C9A66")     // SC-fadm 0x0033
    public static let additionalEndSummaryUUID = CBUUID(string: "CE06003A-43E5-11E4-916C-0800200C9A66")  // SC-fadm 0x003A

    /// The serial the virtual erg reports in its logs. A deliberately synthetic
    /// value — the emulator's behavior is calibrated against a real PM5, but no
    /// real device identity ships with it.
    public static let virtualSerialNumber = "000000000"

    /// Firmware truth (captured): a split-less public-dialect distance program
    /// under 500m is rejected (min-split artifact). Mirrors the same floor the
    /// consuming app must respect; kept local so the emulator is self-contained.
    public static let pm5MinProgrammableDistance = 500

    // MARK: - Configuration (launch-arg tailorable athlete profile)

    public struct Config {
        /// Base pace, seconds per 500m (app plausibility window: 61-599).
        var paceSecondsPer500: Double = 120
        /// SC-mib2 finishing kick: from `finishKickAfterSeconds` into a piece, the athlete
        /// rows at `finishKickPace` instead of the base pace. Without it the emulator rows one
        /// constant pace ±2s jitter, so the LAST instantaneous sample and the piece MEAN are the
        /// same number — and a fixture built on it cannot tell "persisted the average" from
        /// "persisted the final stroke" (feedback_mocks_must_discriminate). Real athletes sprint
        /// the last 30s; a real 5-min device capture finished 4.7 s/500m faster than its mean,
        /// which is exactly what made the defect visible on hardware and invisible on the sim.
        /// 0 = OFF, bit-identical to today. NB the 0x0039 summary pace was never part of the
        /// SC-flvf gap — it computes total-time ÷ total-distance directly in the summary
        /// emitter; the gap this knob exposed was the LIVE avg-pace fields (0x0032 / 0x0033
        /// split / FTMS), which rode a tick-mean of instantaneous paces until SC-flvf aligned
        /// avgPace() to elapsed/(distance/500).
        var finishKickPace: Double = 0
        var finishKickAfterSeconds: Double = 20
        /// SC-3wbx HR RECOVERY: once a piece is over, heart rate decays toward `hrRecoveryRestingBPM`
        /// instead of freezing at its final value. 0 = OFF (frozen — bit-identical to today).
        ///
        /// The hardware truth it models: a strap keeps reporting after the piece ends and the athlete
        /// RECOVERS — a real device capture had HR still falling 10+ minutes past completion, down to
        /// 74 bpm from a workout max of 124. The emulator froze instead, and a frozen number cannot
        /// drag an average anywhere, which is why the defect where a finished workout's "average"
        /// kept sliding was invisible to every sim fixture ever run.
        ///
        /// Exponential toward the floor (fast at first, then slow) because that is the shape real
        /// recovery has; `hrRecoveryTau` is the time constant in seconds. Applies only AFTER a piece
        /// ends (ended/logged/idle) — interval REST is deliberately excluded, since changing HR there
        /// would move existing fixtures' per-interval HR and zone-time assertions.
        var hrRecoveryRestingBPM: Int = 0
        var hrRecoveryTau: Double = 75
        /// Stroke rate, strokes per minute (app window: 1-59, |Δ|≤10 between frames).
        var strokeRate: Int = 24
        /// HR ramp (strap-on-PM5 model): start → peak at ~0.55 bpm/s.
        var hrStart: Int = 95
        var hrPeak: Int = 152
        /// Seconds from arm (or Just Row entry) to the first pull.
        var startDelay: Double = 4.0
        /// Strap paired to the erg: HR in 0x0032[6] + FTMS[16] + 0x0039[11].
        /// No strap: 0xFF / 0x00 / 0x00 (captured sentinel difference per channel).
        var strapPresent: Bool = true
        /// SemperClock-mwqp2 (DEVICE-CONFIRMED 2026-08-27 on a physical PM5): a PM5-RELAYED strap drop
        /// is a FLAT LINE, not silence — the erg REPEATS the last HR value at full cadence.
        /// Measured: 123 bpm held 45.5 s, 114 identical samples, inter-sample gap 0.81 s.
        ///
        /// THIS IS NOT A VARIANT OF A GAP KNOB, and that distinction is the whole point: a gap
        /// models ABSENCE (samples stop). This models PRESENCE OF A LIE — every frame keeps
        /// arriving, well-formed, at the normal rate, and only the CONTENT is frozen. Any
        /// detector built on silence, last-sample-age or sample-count reads perfectly healthy
        /// straight through it, so a cure for one can be blind to the other.
        ///
        /// `hrHoldSeconds` is how long the freeze lasts; 0 = off (default, no behaviour change).
        var hrHoldSeconds: Double = 0
        /// When the freeze begins, in seconds of SESSION time (`totalTicks` x 0.5s) — the
        /// monotonic clock, NOT per-piece rowing time, so the window is a single event that
        /// spans interval boundaries the way a real strap drop does. Default 30 s: late enough
        /// that the ramp has climbed well clear of `hrStart` (so the frozen value is
        /// distinguishable from the starting one), early enough to fit inside short fixtures.
        var hrHoldAtSeconds: Double = 30
        /// SemperClock-5d22: the strap relay's gap, the half `hrHoldSeconds` is not: frames keep arriving at the
        /// normal rate and the live HR reads as no belt for `hrGapStartSeconds` <= t < `hrGapEndSeconds`, t in
        /// SESSION seconds for the same reason as the hold. `hrGapEndSeconds` 0 = off (default, no behaviour
        /// change). A MODEL: a seeded single window, not a measured jitter distribution from any erg.
        var hrGapStartSeconds: Double = 0
        var hrGapEndSeconds: Double = 0
        /// Seeded RNG so any run is replayable (seed printed in the session header).
        var seed: UInt64 = 0
        /// Piece-clock script events, e.g. "stop@120,resume@130" (P1b: stop/resume only).
        var script: [ScriptEvent] = []
        /// CSAFE response latency (captured ack gap ~0.25-0.4s). Tests set 0 for
        /// synchronous assertions.
        var responseLatencySeconds: Double = 0.3
        /// P2a (SC-7nqt.2): hold the 0x0039 for N seconds AFTER the workoutEnd →
        /// workoutLogged transition while the 2Hz status streams keep flowing.
        /// Captured truth (pm5-older-logs-truths.md §4): +0.5-3.5s after
        /// workoutEnd, order vs 0x0C nondeterministic (both captured); larger
        /// delays are a deliberate stress knob, not observed hardware behavior.
        /// Pins the summary AFTER the app's result save (SC-fnka/SC-lv7o/
        /// SC-q77u races). 0 = off — P1 timing (summary one frame before the
        /// logged park) is bit-identical.
        var summaryDelaySeconds: Double = 0
        /// SC-7xs4 / SC-k4vu: `-VirtualPM5SummaryNeverArrives` — the end-of-workout
        /// summary is LOGGED by the erg but NEVER delivered on the wire. The 0x0039
        /// AND its paired 0x003A are both dropped: they share one logEntryDate/time
        /// and a consumer pairs them, so a lone 0x003A is a shape this path cannot
        /// produce, and stashing one forever would model a DIFFERENT defect than the
        /// missing official record. Distinct from `summaryDelaySeconds`, which only
        /// ever makes the summary LATE — a held summary is always delivered in the
        /// end, so "never arrives" was unreachable before this knob. The two COMPOSE:
        /// with both on, the summary is held for the delay and then dropped at the
        /// end of the hold, which is the honest model of a loss that happens at
        /// delivery time rather than at log time. false = off (bit-identical).
        var summaryNeverArrives: Bool = false
        /// SC-7xs4 / SC-k4vu: `-VirtualPM5AdditionalSummaryNeverArrives` — the
        /// NARROWER sibling. The 0x0039 lands normally and only the paired 0x003A is
        /// lost, so the consumer ends up with an official record that LOOKS complete
        /// while exactly the 0x003A-contributed fields (split count, average watts,
        /// erg-truth calories, total rest time) are missing. That is the field shape
        /// SC-7xs4 recorded from three back-to-back pieces, and it is a strictly
        /// different observable from losing the whole record — hence its own switch
        /// rather than a second meaning bolted onto the first. Implied by
        /// `summaryNeverArrives` (which drops both). false = off (bit-identical).
        var additionalSummaryNeverArrives: Bool = false
        /// P2b (SC-7nqt.2): boot with leftover meters on the cumulative odometer,
        /// as if an earlier unterminated bout left them behind. JustRow entry
        /// resets it (P1 rule); a programmed piece shows the real stale window —
        /// leftover distance visible until the program's armed zeros land
        /// (SC-9i07/SC-wmoo.1/SC-bca1 repro). 0 = off.
        var initialOdometerMeters: Int = 0
        /// P2c (SC-7nqt.2): after the app-driven piece completes AND its 0x0039
        /// is delivered, the virtual athlete keys a manual N-meter piece on the
        /// erg keypad (no CSAFE exchange), rows it to completion, and a SECOND
        /// legitimate 0x0039 lands in the app (SC-0bjb: accept-gate never closes;
        /// cooldown overwrites the saved result). 0 = off.
        var cooldownPieceMeters: Int = 0
        /// SemperClock-ypaqi (E2 12-21): `-VirtualPM5CooldownImmediate <m>` — the athlete never stops: `cooldownImmediateGapSeconds`
        /// (`-VirtualPM5CooldownImmediateGap <s>`, 0.1...0.45, default 0.2) after a DISTANCE piece ends, the erg is already in a new
        /// Just Row piece and sends one 0x0031 at <m> metres, OFF the 0.5 s tick, then keeps that piece (counters reset). Lands a new
        /// piece's frame inside the app's 0.5 s target-reached → completion window, which the tick-driven cooldown (10 s walk +
        /// stale window + start delay) never can. REFUSED unless -VirtualPM5SummaryNeverArrives is also set: the piece leaves its
        /// .ended walk early, so no 0x0039 could arrive anyway, and a summary landing in the window would hide the bug. 0 = off.
        var cooldownImmediateMeters: Int = 0
        var cooldownImmediateGapSeconds: Double = 0.2
        /// SC-7nqt.12 / SC-fadm: -VirtualPM5IntervalUnbounded — model the REAL erg's
        /// behavior of IGNORING SET_WORKOUTINTERVALCOUNT (0x18): keep arming work→rest
        /// zombie intervals PAST the programmed count, ending ONLY on manual TERMINATE
        /// (which then emits the interval 0x0039 + 0x003A and walks to re-arm). OFF =
        /// today's count-honoring self-terminate (bit-identical when the flag is absent).
        var intervalUnbounded: Bool = false
        /// SC-o1ur: `-VirtualPM5StuckWorkoutRow` — reproduce the ACCEPTED-BUT-NEVER-ARMING
        /// program, the real-firmware failure captured on a tethered PM5 2026-08-04. While a
        /// piece is LIVE the erg ACKs the program frame at the CSAFE layer (the app sees `ok`,
        /// no reject, no retry) yet the workout engine ignores it entirely: counters are NOT
        /// zeroed and the phase stays rowing, so no fresh sub-50m status frame is ever emitted
        /// and the consumer's fresh-piece gate can never release.
        ///
        /// This exists to attack the emulator's own documented blindspot — VirtualPM5 resets
        /// its odometer instantly on ANY program frame, which is precisely why four rounds of
        /// prior SC-o1ur/SC-ir36/SC-nc2x fixes went green in sim and failed on hardware. With
        /// this flag the gate can actually reach its timeout in sim, making the RECOVERY
        /// sequence (frame order, settle timing, bounded retry, final reprogram) observable.
        ///
        /// Deterministic by COUNT rather than by phase: the first `stuckWorkoutRowIgnoreCount`
        /// program frames are ACKed and ignored, then programming behaves normally. Keying on
        /// the erg phase instead proved useless — the app's routine segment teardown sends
        /// GoFinished before the next program, so the erg was never in a live phase when the
        /// program landed and the trap never sprang. A count forces exactly one gate timeout
        /// (and therefore exactly one recovery walk) whatever the surrounding choreography.
        ///
        /// While the flag is on, GoFinished (0x86) from a LIVE piece is also accepted, modelling
        /// the spec-legal escape the recovery walk depends on. ANSWERED on hardware since: real
        /// firmware does NOT honour GoFinished from a live `workoutRow` — it REJECTED it (F1 19 19)
        /// (2026-08-14 tether, build_results/ergday-20260814/iphone-tether.log) :1229; SemperClock-zm5vr), so this accepting branch is a model only.
        /// 0 = OFF, bit-identical to today.
        var stuckWorkoutRowIgnoreCount: Int = 0
        var stuckWorkoutRow: Bool { stuckWorkoutRowIgnoreCount > 0 }
        /// SemperClock-gx4fl: `-VirtualPM5IgnoreProgramNumber <n>` — only the n-th program since the app started is ACKed and
        /// not armed, and the clear of the TERMINATE before it is lost, so the counters keep the piece before it. `stuckWorkoutRow` always takes the FIRST ones, so a second row in one workout could not be hit. It does
        /// not accept GoFinished from a live piece: the device rejects that. 0 = OFF, bit-identical to today.
        var ignoredProgramNumber: Int = 0
        /// SC-o1ur (attempt 6): `-VirtualPM5DirtyOdometer <m>` — boot the erg as a LINGERING,
        /// UN-TERMINATED Just Row: phase `workoutRow`, workoutType Just Row (0x01), cumulative
        /// odometer already at <m> meters, athlete stepped off — distance FROZEN while the piece
        /// clock keeps ticking (the b888 pre-arm signature: distance bytes constant across
        /// frames, elapsed incrementing). Faithful to build_results/ergday-2026-08-10/
        /// tether-b888.log L1737-L2204: the erg is dirty for a reason the app cannot recover
        /// from its own bookkeeping (athlete rowed the erg standalone / app relaunch wiped the
        /// in-memory proxy flag), so an un-park gated on `lastSentProgramWasLingeringJustRow`
        /// never fires — exactly how five sim-green fixes died on hardware. Behavior while the
        /// linger is active:
        ///   • a typed program frame is ACKed and INSTALLED (0x0031 workoutType flips) but the
        ///     odometer is NOT zeroed and the phase stays workoutRow (b888 L1847) — no fresh
        ///     sub-50m frame is ever emitted, so an un-un-parked consumer's fresh-piece gate
        ///     MUST time out;
        ///   • TERMINATE is ACKed at the control layer and IGNORED by the rowing engine
        ///     (2026-08-04 tether truth: TERMINATE at workoutRow left the next 0x0031
        ///     byte-identical but for elapsed) — a fix that fires only a bare TERMINATE
        ///     therefore CANNOT go green against this knob;
        ///   • GoFinished ENDS the linger — the OPTIMISTIC branch. MEASURED otherwise on
        ///     hardware (2026-08-14 tether, build_results/ergday-20260814/iphone-tether.log): a PM5 lingering
        ///     mid-piece (:1212, workoutRow d=76.8 m) REJECTED GoFinished (:1229, F1 19 19); GoIdle
        ///     (:1263) → TERMINATE (:1295) → settled at waitToBegin (:1298) → the next arm CLEAN
        ///     (:1330, d=0.0); the same on a calorie piece (:20497-:20583) — 2 of 2 walks escaped
        ///     (SemperClock-zm5vr). After this branch GoIdle / TERMINATE / programs behave normally.
        /// 0 = off, bit-identical to today. Distinct from `initialOdometerMeters` (erg IDLE on
        /// stale counters; a program's armed zeros land normally) and from the app-side
        /// -VirtualPM5LingerJustRow harness (the APP programs the Just Row itself, which only
        /// exercises the proxy-flag path b888 proved insufficient).
        var dirtyOdometerMeters: Int = 0
        var dirtyOdometer: Bool { dirtyOdometerMeters > 0 }
        /// SC-o1ur review: `-VirtualPM5DirtyOdometerRejectGoFinished` — the PESSIMISTIC branch
        /// of the 0x86-from-workoutRow unknown: while the linger is active, GoFinished is
        /// REJECTED (proper CSAFE reject status; linger unchanged) instead of ending the piece.
        /// Every captured ACCEPTED 0x86 was sent from an inUse-PARKED state (17/17), so real
        /// firmware may well refuse it from a live workoutRow; this knob proves the consumer
        /// fails LOUDLY under that model (no retry chain racing the walk, DIRTY oracle fires)
        /// rather than corrupting. Riding flag — no effect unless `dirtyOdometer` is on.
        var dirtyOdometerRejectGoFinished = false
        /// SC-lnp1 review: `-VirtualPM5IgnoreTerminateAtWorkoutRow` — the PESSIMISTIC model of
        /// state commands at a LIVE piece, RejectGoFinished-style but needing no boot-time
        /// linger: it bites ANY piece the athlete is actively rowing (e.g. SC-lnp1's residual
        /// Just Row still live at the interval buzzer). Three rules, each an ERG DAY truth:
        ///   • a bare TERMINATE is ACKed at the control layer and IGNORED by the rowing engine
        ///     (2026-08-04 tether truth: next 0x0031 byte-identical but for elapsed;
        ///     wedge-implicated) — a completion-time park that fires only a bare TERMINATE
        ///     CANNOT go green against this knob;
        ///   • GoFinished (0x86) is REJECTED (proper CSAFE reject; toggle repeats per the
        ///     flip-on-accept rule) — DEVICE-CONFIRMED 2026-08-14 (F1 19 19, SC-o1ur attempt
        ///     six), no longer the open question the DirtyOdometer knobs modeled;
        ///   • GoIdle IS honored — DEVICE-CONFIRMED 2026-08-14: GoIdle → TERMINATE from
        ///     workoutRow settles the erg to waitToBegin and the next program arms CLEAN
        ///     d=0.0. Modeled as GoIdle ending-and-parking the live piece (frozen carryover,
        ///     state 0x0C, NO 0x0039 — the piece never completed), after which TERMINATE takes
        ///     the captured terminate-from-logged walk (stale window → cleared idle zeros).
        ///     GoIdle alone is deliberately NOT modeled as zeroing — the proven cadence is the
        ///     pair.
        /// OFF = bit-identical to today (the default keeps the optimistic mid-row-TERMINATE
        /// model that avoids stranding `.rowing`; see handleTerminate's UNCAPTURED-corner note).
        var ignoreTerminateAtWorkoutRow = false
        /// SC-0wi8: `-VirtualPM5OfflineACKWhileRowing` — the erg ACKs a program frame that lands
        /// on a LIVE piece with prevFrameStatus `.ok` and slaveState `.offline`, then WEDGES.
        ///
        /// This attacks a second emulator blindspot, distinct from `stuckWorkoutRow`. Today a
        /// program arriving mid-piece is REJECTED here (`pieceActiveRejectsPrograms`, captured
        /// F1 99), so the emulator can never reach `handleProgramDefinitionACK` — the consumer's
        /// entire offline-ACK branch (SC-oi60, shipped v2.62.18) is unreachable in sim and
        /// shipped unexercised. Real firmware ACKs `.offline` on a rowing erg (the 888 log corpus:
        /// 8/9 offline ACKs arrived with MOVING Just Row data), which is what makes SC-oi60's
        /// recovery walk fire against a live piece.
        ///
        /// WEDGE MODEL (hardware-behavioral, corroborated by the in-repo truths but UNPROVEN as a
        /// causal chain — the SC-o1ur capture proves TERMINATE is a no-op on an ALREADY-wedged
        /// erg, not that this walk wedges a healthy one; hardware re-confirm rides ERG DAY 2):
        ///   • the definition is BINNED — no arm, no counter reset;
        ///   • TERMINATE / GoFinished / GoIdle become no-ops, so the recovery walk cannot escape;
        ///   • 0x0031 keeps streaming with distance FROZEN and the piece clock still ticking;
        ///   • FTMS instantaneous pace drops OUT of the consumer's 60..600 plausibility window.
        /// Deliberately NOT a disconnect: the app must keep believing the erg is connected, or the
        /// surfaces blank instead of holding a stale value and the repro proves the wrong thing.
        /// OFF = bit-identical to today.
        var offlineACKWhileRowing: Bool = false
        /// SemperClock-knzv: the walk SC-oi60 saw on a real erg. After a TERMINATE from a parked piece the erg reports
        /// terminate, then rearm, and only then waitToBegin; a program landing in that walk is ACKed offline, flips 0x0031
        /// byte 6, and is erased to Just Row by the erg's own rearm. Default off, which keeps the captured stale window.
        /// The behaviour is device-confirmed; the order of the states comes from SC-oi60's notes, not a frame-by-frame
        /// capture, and 5 frames (2 s) is a MODEL of the device's 2.0-2.5 s. Whether the app holds on these states is
        /// SemperClock-dio8t's simulator proof. Refuses beside `-VirtualPM5OfflineACKWhileRowing`: two offline games at once measure nothing.
        var eraseProgramOnTeardown: Bool = false
        /// SemperClock-q9jho: the first 0x0031 after a TERMINATE from the logged park repeats the park (0x0C, the previous piece's
        /// distance and type) — every real-PM5 tether shows it (13/13 frames). Only with `eraseProgramOnTeardown`; OFF = today.
        var terminateEchoesLoggedPark: Bool = false
        /// SC-2rqd: `-VirtualPM5RowDuringRest` — the athlete keeps stroking through rest
        /// windows instead of stepping off between pieces. After each piece ends (and after a
        /// glide-down of `rowDuringRestQuietSeconds`), the 0x0032 stroke-rate byte reads the
        /// configured SPM while the erg has NO running piece (parked/idle/armed — the un-armed
        /// flywheel signal SC-eye8's early-rowing detector keys on, unreachable in sim before
        /// this knob because the default athlete only rows once armed), and a program landing
        /// mid-stroke flywheel-starts immediately with no startDelay wind-up — so the armed
        /// piece banks real 0x0031 meters during the remaining rest (the SC-qq4w banking shape;
        /// SC-lnp1's counting-gate A-side). Parked 0x0031 counters stay FROZEN (captured
        /// logged-park truth) and the parked state stays 0x0C: whether a real PM5 instead spawns
        /// a Just Row when pulled on a parked results screen is hardware-UNPROVEN (ERG DAY) —
        /// this is the OPTIMISTIC model where the arm still lands cleanly. false = off,
        /// bit-identical to today.
        var rowDuringRest: Bool = false
        /// SC-2rqd: seconds of glide-down quiet between a piece ending and the athlete resuming
        /// strokes (`-VirtualPM5RowDuringRestQuiet <s>`). Default 3 — long enough that the
        /// app's 1Hz rest sampler reliably observes a strokeRate==0 tick (the SC-eye8 detector's
        /// quiet-gate precondition). 0 = the athlete literally never stops: the detector's
        /// quiet-tick gate then correctly refuses to fire, which is itself a provable property.
        /// Meaningless without `rowDuringRest`.
        var rowDuringRestQuietSeconds: Double = 3.0
        /// SemperClock-n8e4 (owner ruling 2026-10-10): `-VirtualPM5StepOffSeconds <s>` — after each piece ENDS
        /// (its own target, or a TERMINATE mid-row) the virtual athlete steps OFF the erg for `<s>` seconds, doing the
        /// round's other movements, and an armed piece does not start until they are back:
        /// flywheel start = max(arm + startDelay, piece end + s). The default athlete re-mounts `startDelay` after every
        /// arm, so in a mixed round (row → floor → row) whose app arms the next piece DURING the floor leg it rowed that
        /// piece through the floor (measured 20260822-170421, AMRAPRowGate: only R1 rowed its 250 m; R3-R8 were
        /// byte-identical 69 m). The first piece of a session is never held. 0 = off, bit-identical. Mutually
        /// exclusive with `rowDuringRest` (the opposite athlete): the pair is refused, never merged.
        var stepOffSeconds: Double = 0
        /// SC-qv39: `-VirtualPM5SpindownResidual <m>` — the ERG DAY 2026-08-14 device truth
        /// (tether build_results/ergday-20260814/iphone-tether.log, RFT window after L20488):
        /// a round re-arm fired while the flywheel was still spinning down and the erg ACCEPTED
        /// the program ONTO the residual odometer (ARM-ODOMETER DIRTY d=19.8) — the counter then
        /// RAN FROM the residual, so the piece "completed" at counter=target having done
        /// target−residual real work (~1-2 phantom cal that round pre-fix). Model, one-shot:
        ///   • at the FIRST piece end, the residual arms (`spindownResidualPending`);
        ///   • a teardown TERMINATE's clearToIdle zeros then RE-ACCRUE to <m> (the still-
        ///     spinning flywheel writes meters onto the zeroed counter — how the device's
        ///     counter read 19.8 at install), keeping the idle/stale wire continuous;
        ///   • the next RESETTING-NATIVE arm (distance/calorie/interval — exactly the scope of
        ///     the app's SC-qv39 re-baseline; TIME retains counters by its own rule and Just Row
        ///     is never gate-audited) consumes the one-shot: counter PRE-LOADED at <m>, NO
        ///     reset ever follows, 0x0031 climbs from the residual, WORKOUTEND at
        ///     counter=target. Every later arm is CLEAN (device night: next arm CLEAN).
        /// Distinct from `dirtyOdometerMeters` (boot-time linger whose routes all self-heal —
        /// GoFinished ends the linger → armed zeros land, or the reset-watch corrects; proven
        /// by the 2026-08-15 run1/run2/run5a sweeps) and from `initialOdometerMeters` (idle
        /// stale counters, programs land normally). Keep <m> < 50 for the gate-release shape
        /// (device truth 19.8; ≥50 exercises the fresh-piece-gate timeout instead). The
        /// distance axis only is modeled — the erg-side residual CAL counter is NOT pre-loaded
        /// (the app's deferred cal stamp reads the live 0x0033 either way). 0 = OFF,
        /// bit-identical to today.
        var spindownResidualMeters: Int = 0
        var spindownResidual: Bool { spindownResidualMeters > 0 }
        /// SC-6qh6: `-VirtualPM5ParkedOdometerUntilStroke` — the hardware truth this emulator has
        /// been silently contradicting since P1. DEVICE-CONFIRMED 2026-08-16 (real PM5, build
        /// 1026, 4x500m/60s): interval 3's program was ACKed and INSTALLED, and the
        /// erg then sat in `waitToBegin` for ~18s STILL REPORTING d=500.0 — the PREVIOUS piece's
        /// odometer. A PM5 does not zero its counter when it accepts a piece; the FIRST STROKE
        /// does. The emulator zeroes at install (`resetPieceCounters()` inside the arm
        /// transition), so a stationary armed erg here always emits a fresh sub-50m frame
        /// immediately and any consumer gate keyed on the odometer releases at once. That is
        /// precisely why five sim-green runs never saw SC-6qh6.
        ///
        /// Model — wire-level only, so no internal accounting shifts:
        ///   • at each piece end the ended piece's distance is held (`parkedOdometerHold`);
        ///   • for the whole `.armed` (waitToBegin, 0x00) window the 0x0031 DISTANCE field reports
        ///     that held value instead of the armed zeros — frozen, exactly the device signature
        ///     (26 identical d=500.0 frames). `elapsed` is NOT held: the captured armed frames
        ///     already carry the post-reset clock and the device evidence is about distance.
        ///   • at flywheel start the hold is released and the piece runs from 0 as always.
        /// Applies to resetting natives only (distance/calorie/interval — the gate-audited set);
        /// a TIME or Just Row arm clears the hold, since neither is ever gate-audited. Yields to
        /// `spindownResidualMeters`, which models a DIFFERENT arm-time counter truth (install
        /// accepted ONTO residual motion, counter then climbing from it) and would otherwise be
        /// masked by the hold.
        ///
        /// Consumer assertion this knob exists to make provable: an ACK-proven install parked at
        /// waitToBegin must arm with NO recovery walk (grep the runtime log for "Fresh-piece gate
        /// timed out" — must be ABSENT) and the eventual first accepted 0x0031 must read
        /// `SC-o1ur ARM-ODOMETER CLEAN`. A consumer that releases its gate on the held value
        /// instead fails the OTHER way and phantom-completes (the SC-apma shape), so the knob
        /// discriminates both failure modes, not just one. false = OFF, bit-identical to today.
        var parkedOdometerUntilStroke: Bool = false
        /// SemperClock-3ylom rig (master ruling 2026-12-11): `-VirtualPM5FirstFrameDelaySeconds <s>` — after each
        /// program is accepted the erg sends NO telemetry notify (0x0031, 0x0032, 0x0033, 0x0035, FTMS 0x2AD1) for
        /// `<s>` seconds; CSAFE responses and 0x0039/0x003A still flow. Device truth 2026-07-25 (real PM5, iPad chipper):
        /// re-arms took 5-10 s, while this emulator's first frame of a new piece lands within one tick, so the app's
        /// window between an arm and its first handled frame (where 3ylom lives) was ~0.5 s in every sim run. Range
        /// (0, 10] s: under the consumer's 12 s fresh-piece gate timeout. 0 = OFF, bit-identical to today.
        var firstFrameDelaySeconds: Double = 0
        /// SC-7nqt.2.4: `-VirtualPM5InitialState 'inProgress:<target>m@<current>m'` —
        /// the erg boots ALREADY mid-piece (a distance row `current`/`target` m in),
        /// so the app connects to a running piece it never programmed (cold adoption).
        /// The app's start-of-workout program is then refused (piece active, F1 99) and
        /// it recovers onto the live stream — the same path a transient reconnect takes,
        /// but from cold boot. nil = off.
        var initialInProgress: (targetMeters: Int, currentMeters: Int)?

        /// SemperClock-p9h7z: the pace that was ASKED FOR and refused, when it was present but
        /// outside the band. `nil` when nothing was refused. Recorded so the session-start line
        /// can say a request was dropped — the log used to print only the EFFECTIVE pace, which
        /// is true and gives no hint that a different one was requested.
        var refusedPaceRequest: Double?

        /// SemperClock-p9h7z — THE BAND, IN ONE PLACE, AND PURE SO A TEST CAN REACH IT.
        ///
        /// `-VirtualPM5Pace 58` used to be swallowed in silence: it fails `> 60` on BOTH branches
        /// below, nothing assigns, and the run proceeds at the DEFAULT 120 s/500m while looking
        /// entirely normal. That is how it came to be filed as a non-monotonic knob — pace 70 gave
        /// 977 W and "pace 58" gave 213 W, which is simply the default's 202.5 W plus jitter. The
        /// ordering was never violated; the request was discarded.
        ///
        /// The fallback is KEPT deliberately — refusing to launch would redden every rig that
        /// passes a stale value — but it is no longer silent.
        static func resolvePace(requested: Double?, fallback: Double) -> (pace: Double, refused: Double?) {
            guard let r = requested else { return (fallback, nil) }
            return (r > 60 && r < 600) ? (r, nil) : (fallback, r)
        }

        /// SemperClock-ku11: an explicit pace of 62 IS the tuned window, so it does not detune -VirtualPM5RIRTPullDuringRest.
        /// The gate always passes a pace; without this it could never reach the armed scenario. Any other explicit pace
        /// detunes, including a refused one, which resolves to the fallback.
        static func pullDuringRestPaceOverridden(explicitPace: Bool, resolvedPace: Double) -> Bool {
            explicitPace && resolvedPace != 62
        }

        /// SemperClock-5d22: `a-b` seconds, 0 <= a < b <= 3600. nil = refused, never clamped into a different window.
        static func parseHRGapWindow(_ raw: String?) -> (start: Double, end: Double)? {
            // One '-' leaves no room for a negative a, and NaN or infinity fail the comparisons.
            guard let parts = raw?.split(separator: "-", omittingEmptySubsequences: false), parts.count == 2,
                  let a = Double(parts[0]), let b = Double(parts[1]), a < b, b <= 3600 else { return nil }
            return (a, b)
        }

        /// SemperClock-3ylom rig: `-VirtualPM5FirstFrameDelaySeconds` parsed once, purely (unit-locked). nil = not given
        /// (OFF). A number in (0, 10] is the hold; anything else — missing value, non-numeric, 0, negative, over 10,
        /// NaN — is a refusal with its reason and seconds 0.
        static func resolveFirstFrameDelay(_ raw: String?) -> (seconds: Double, refusal: String?) {
            guard let raw else { return (0, nil) }
            let t = raw.trimmingCharacters(in: .whitespaces)
            guard let s = Double(t), s.isFinite, s > 0, s <= 10 else {
                return (0, "'\(raw)' REFUSED — needs (0, 10] seconds; first-frame hold OFF (SemperClock-3ylom rig)")
            }
            return (s, nil)
        }

        /// SemperClock-gx4fl: `-VirtualPM5IgnoreProgramNumber` parsed once, purely (unit-locked). A whole number 1...50, and
        /// not beside `-VirtualPM5StuckWorkoutRow`; anything else, a missing value included, is a refusal with number 0 (OFF).
        static func resolveIgnoredProgram(_ arguments: [String]) -> (number: Int, refusal: String?) {
            let flag = "-VirtualPM5IgnoreProgramNumber"
            guard let i = arguments.firstIndex(of: flag) else { return (0, nil) }
            let raw = i + 1 < arguments.count ? arguments[i + 1] : "no value"
            guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(raw), (1...50).contains(n) else {
                return (0, "'\(raw)' REFUSED — needs a whole number 1...50; no program is ignored (SemperClock-gx4fl rig)")
            }
            guard !arguments.contains("-VirtualPM5StuckWorkoutRow") else {
                return (0, "REFUSED beside -VirtualPM5StuckWorkoutRow, which ignores the first programs; this one is off (SemperClock-gx4fl rig)")
            }
            return (n, nil)
        }

        public static func fromLaunchArguments() -> Config {
            var c = Config()
            let d = UserDefaults.standard  // NSArgumentDomain carries -Key value pairs
            // SemperClock-p9h7z: the band check moved into `resolvePace` so it is pure, testable,
            // and stated once. Behaviour for an IN-BAND value is unchanged.
            let requestedPace: Double? = {
                guard d.object(forKey: "VirtualPM5Pace") != nil else { return nil }
                if let s = d.object(forKey: "VirtualPM5Pace") as? String { return Double(s) }
                let n = d.double(forKey: "VirtualPM5Pace")
                return n == 0 ? nil : n
            }()
            let resolved = Config.resolvePace(requested: requestedPace, fallback: c.paceSecondsPer500)
            c.paceSecondsPer500 = resolved.pace
            c.refusedPaceRequest = resolved.refused
            // SC-mib2: windowed into the app's pace plausibility band like -VirtualPM5Pace, so a
            // typo cannot produce a stream the app silently filters out (which would read as a
            // broken fixture rather than a bad argument).
            if d.double(forKey: "VirtualPM5FinishKick") > 60, d.double(forKey: "VirtualPM5FinishKick") < 600 {
                c.finishKickPace = d.double(forKey: "VirtualPM5FinishKick")
            }
            if d.object(forKey: "VirtualPM5FinishKickAfter") != nil {
                c.finishKickAfterSeconds = min(3600, max(0, d.double(forKey: "VirtualPM5FinishKickAfter")))
            }
            // SC-3wbx: clamped to a plausible resting band — a "recovery" floor above the athlete's
            // working HR would silently invert the model instead of erroring.
            if d.integer(forKey: "VirtualPM5HRRecovery") > 0 {
                c.hrRecoveryRestingBPM = min(120, max(30, d.integer(forKey: "VirtualPM5HRRecovery")))
            }
            if d.object(forKey: "VirtualPM5HRRecoveryTau") != nil {
                c.hrRecoveryTau = min(600, max(5, d.double(forKey: "VirtualPM5HRRecoveryTau")))
            }
            if d.integer(forKey: "VirtualPM5SPM") > 0 { c.strokeRate = min(59, max(10, d.integer(forKey: "VirtualPM5SPM"))) }
            if d.integer(forKey: "VirtualPM5HRStart") > 0 { c.hrStart = d.integer(forKey: "VirtualPM5HRStart") }
            if d.integer(forKey: "VirtualPM5HRPeak") > 0 { c.hrPeak = d.integer(forKey: "VirtualPM5HRPeak") }
            if d.object(forKey: "VirtualPM5StartDelay") != nil { c.startDelay = max(0, d.double(forKey: "VirtualPM5StartDelay")) }
            if d.object(forKey: "VirtualPM5Strap") != nil { c.strapPresent = d.bool(forKey: "VirtualPM5Strap") }
            if d.object(forKey: "VirtualPM5Seed") != nil, d.integer(forKey: "VirtualPM5Seed") > 0 {
                c.seed = UInt64(d.integer(forKey: "VirtualPM5Seed"))
            } else {
                c.seed = UInt64.random(in: 1...UInt64.max)
            }
            if let script = d.string(forKey: "VirtualPM5Script") {
                c.script = ScriptEvent.parse(script)
            }
            // Windowed like the P1 knobs: absurd values would trap the Int()
            // conversions downstream (tick countdown, elapsed×100 wire bytes).
            if d.object(forKey: "VirtualPM5SummaryDelay") != nil {
                c.summaryDelaySeconds = min(3600, max(0, d.double(forKey: "VirtualPM5SummaryDelay")))
            }
            // SC-7xs4 / SC-k4vu: the DROP knobs. Presence-only (no value to window) and
            // DEFAULT OFF — a summary can never go missing unless a launch argument asked
            // for it by name.
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5SummaryNeverArrives") {
                c.summaryNeverArrives = true
            }
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5AdditionalSummaryNeverArrives") {
                c.additionalSummaryNeverArrives = true
            }
            if d.integer(forKey: "VirtualPM5InitialOdometer") > 0 {
                c.initialOdometerMeters = min(1_000_000, max(0, d.integer(forKey: "VirtualPM5InitialOdometer")))
            }
            if d.integer(forKey: "VirtualPM5CooldownPiece") > 0 {
                c.cooldownPieceMeters = min(1_000_000, max(0, d.integer(forKey: "VirtualPM5CooldownPiece")))
            }
            // SemperClock-ypaqi: -VirtualPM5CooldownImmediate <m> (1...1000) [+ -VirtualPM5CooldownImmediateGap <s>, 0.1...0.45]. Refuses aloud, never clamps
            // into a different knob: out of range, or without -VirtualPM5SummaryNeverArrives, it stays OFF.
            if d.object(forKey: "VirtualPM5CooldownImmediate") != nil {
                let m = d.integer(forKey: "VirtualPM5CooldownImmediate")
                let g = d.object(forKey: "VirtualPM5CooldownImmediateGap") != nil ? d.double(forKey: "VirtualPM5CooldownImmediateGap") : 0.2
                if !(1...1000).contains(m) || !(0.1...0.45).contains(g) {
                    print("🧪 VPM5 ❌ -VirtualPM5CooldownImmediate REFUSED: metres \(m) (1...1000) / gap \(g)s (0.1...0.45: under 0.1 s the app's 100 ms dedup drops the frame) out of range — OFF (SemperClock-ypaqi)")
                } else if !ProcessInfo.processInfo.arguments.contains("-VirtualPM5SummaryNeverArrives") {
                    print("🧪 VPM5 ❌ -VirtualPM5CooldownImmediate REFUSED: needs -VirtualPM5SummaryNeverArrives (a summary in the window hides the bug) — OFF (SemperClock-ypaqi)")
                } else {
                    c.cooldownImmediateMeters = m
                    c.cooldownImmediateGapSeconds = g
                }
            }
            // SC-9ir8 pre-arm-race lock scenario: deterministic race-window timing
            // (250m @ 62 s/500m + 2s startDelay completes ~33s into a 45s EMOM
            // interval; a regressed pre-arm chain would land ~4s BEFORE the
            // boundary). Explicit -VirtualPM5Pace/-VirtualPM5StartDelay still win.
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5PreArmRace") {
                if d.object(forKey: "VirtualPM5Pace") == nil { c.paceSecondsPer500 = 62 }
                if d.object(forKey: "VirtualPM5StartDelay") == nil { c.startDelay = 2 }
            }
            // SC-is2m.1 counting-gate lock: a short startDelay + fast pace so the pre-armed
            // erg flywheel-starts ~2s into the rest window and rows real meters DURING rest —
            // the early pull the app's counting-gate must discard. Explicit overrides win.
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5RIRTPullDuringRest") {
                let paceOverridden = pullDuringRestPaceOverridden(explicitPace: d.object(forKey: "VirtualPM5Pace") != nil, resolvedPace: c.paceSecondsPer500)
                let delayOverridden = d.object(forKey: "VirtualPM5StartDelay") != nil
                if !paceOverridden { c.paceSecondsPer500 = 62 }
                if !delayOverridden { c.startDelay = 2 }
                // SC-s2a3: the tuned 62/2 window is what makes the SC-is2m.1 scenario real; an
                // explicit pace/startDelay override silently detunes it, so the two outcomes
                // print DISTINCT markers.
                if paceOverridden || delayOverridden {
                    print("🧪 VPM5 🔒 is2m pull-during-rest DETUNED by explicit override — pace=\(c.paceSecondsPer500)s/500m startDelay=\(c.startDelay)s (tuned window NOT armed)")
                } else {
                    print("🧪 VPM5 🔒 is2m pull-during-rest scenario armed — tuned defaults pace=62s/500m startDelay=2s")
                }
            }
            // SC-7nqt.12: unbounded zombie-interval scenario (real erg ignores the 0x18 count).
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5IntervalUnbounded") {
                c.intervalUnbounded = true
            }
            // SC-o1ur: accepted-but-never-arming programs. Default 1 ignored program = exactly
            // one fresh-piece gate timeout; -VirtualPM5StuckWorkoutRowIgnore <n> overrides.
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5StuckWorkoutRow") {
                let n = d.integer(forKey: "VirtualPM5StuckWorkoutRowIgnore")
                c.stuckWorkoutRowIgnoreCount = n > 0 ? min(10, n) : 1
            }
            // SemperClock-gx4fl: one program, by its number. A bad value REFUSES (prints why, stays off).
            let ignored = Self.resolveIgnoredProgram(ProcessInfo.processInfo.arguments)
            if let why = ignored.refusal { print("🧪 VPM5 ❌ -VirtualPM5IgnoreProgramNumber \(why)") }
            c.ignoredProgramNumber = ignored.number
            // SC-o1ur attempt 6: lingering un-terminated Just Row on a dirty odometer (b888).
            if d.integer(forKey: "VirtualPM5DirtyOdometer") > 0 {
                c.dirtyOdometerMeters = min(1_000_000, max(0, d.integer(forKey: "VirtualPM5DirtyOdometer")))
            }
            // SC-o1ur review: pessimistic 0x86 branch — GoFinished rejected while lingering.
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5DirtyOdometerRejectGoFinished") {
                c.dirtyOdometerRejectGoFinished = true
            }
            // SC-lnp1 review: pessimistic live-piece state-command model (TERMINATE ignored,
            // GoFinished rejected, GoIdle→TERMINATE honored — the ERG DAY 2026-08-14 truths).
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5IgnoreTerminateAtWorkoutRow") {
                c.ignoreTerminateAtWorkoutRow = true
            }
            // SC-0wi8: offline-ACK-while-rowing → wedge (the live-piece pace freeze).
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5OfflineACKWhileRowing") {
                c.offlineACKWhileRowing = true
            }
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5EraseProgramOnTeardown") {
                if c.offlineACKWhileRowing {
                    print("🧪 VPM5 ❌ -VirtualPM5EraseProgramOnTeardown REFUSED beside -VirtualPM5OfflineACKWhileRowing (two offline games at once measure nothing) — erase OFF (SemperClock-knzv)")
                } else {
                    c.eraseProgramOnTeardown = true
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5TerminateEchoesLoggedPark") {
                if c.eraseProgramOnTeardown {
                    c.terminateEchoesLoggedPark = true
                    print("🧪 VPM5 🪞 -VirtualPM5TerminateEchoesLoggedPark ON: the first frame after a TERMINATE from the logged park repeats the park (SemperClock-q9jho)")
                } else {
                    print("🧪 VPM5 ❌ -VirtualPM5TerminateEchoesLoggedPark REFUSED without -VirtualPM5EraseProgramOnTeardown (the echo only matters to a walk that can erase) — echo OFF (SemperClock-q9jho)")
                }
            }
            // SC-2rqd: athlete keeps stroking through rest windows (never steps off between
            // pieces). Quiet override windowed 0–60s; 0 = never-stops (see the Config doc).
            if ProcessInfo.processInfo.arguments.contains("-VirtualPM5RowDuringRest") {
                c.rowDuringRest = true
                if d.object(forKey: "VirtualPM5RowDuringRestQuiet") != nil {
                    c.rowDuringRestQuietSeconds = min(60, max(0, d.double(forKey: "VirtualPM5RowDuringRestQuiet")))
                }
            }
            // SemperClock-n8e4: the athlete steps off between pieces, (0, 600] s. A bad value or the pair with
            // -VirtualPM5RowDuringRest REFUSES (prints why, step-off stays off) — never clamped into a different knob.
            if d.object(forKey: "VirtualPM5StepOffSeconds") != nil {
                let s = d.double(forKey: "VirtualPM5StepOffSeconds")
                if c.rowDuringRest {
                    print("🧪 VPM5 ❌ -VirtualPM5StepOffSeconds REFUSED beside -VirtualPM5RowDuringRest (opposite athletes) — step-off OFF (SemperClock-n8e4)")
                } else if s > 0, s <= 600 {
                    c.stepOffSeconds = s
                } else {
                    print("🧪 VPM5 ❌ -VirtualPM5StepOffSeconds '\(d.string(forKey: "VirtualPM5StepOffSeconds") ?? "?")' REFUSED — needs (0, 600] seconds; step-off OFF (SemperClock-n8e4)")
                }
            }
            // SemperClock-mwqp2: PM5-relayed strap drop = REPEAT-LAST-VALUE at unchanged cadence
            // (device truth 2026-08-27: 123 bpm x 45.5 s, 114 identical samples, 0.81 s gaps).
            if d.double(forKey: "VirtualPM5HRHoldSeconds") > 0 {
                c.hrHoldSeconds = min(3600, max(0, d.double(forKey: "VirtualPM5HRHoldSeconds")))
                if d.object(forKey: "VirtualPM5HRHoldAt") != nil {
                    c.hrHoldAtSeconds = min(3600, max(0, d.double(forKey: "VirtualPM5HRHoldAt")))
                }
            }
            // SemperClock-5d22: the flag with a value UserDefaults will not carry (none, or one starting '-') must
            // refuse too, not run the default athlete, so the argv is read as well as the argument domain.
            if d.object(forKey: "VirtualPM5HRGapSeconds") != nil
                || ProcessInfo.processInfo.arguments.contains("-VirtualPM5HRGapSeconds") {
                let raw = d.string(forKey: "VirtualPM5HRGapSeconds")
                if let window = parseHRGapWindow(raw) {
                    c.hrGapStartSeconds = window.start
                    c.hrGapEndSeconds = window.end
                } else {
                    print("🧪 VPM5 ❌ -VirtualPM5HRGapSeconds '\(raw ?? "no value")' REFUSED — needs a-b seconds, 0 <= a < b <= 3600; HR gap OFF (SemperClock-5d22)")
                }
            }
            // SC-qv39: spindown residual — the ERG DAY 2026-08-14 dirty re-arm (d=19.8): the
            // next resetting-native install after a piece end is accepted ONTO residual
            // flywheel meters (counter pre-load, no reset ever; one-shot).
            if d.integer(forKey: "VirtualPM5SpindownResidual") > 0 {
                c.spindownResidualMeters = min(1_000_000, max(0, d.integer(forKey: "VirtualPM5SpindownResidual")))
            }
            // SC-6qh6: a parked armed erg reports the PREVIOUS piece's odometer until a stroke.
            if d.object(forKey: "VirtualPM5ParkedOdometerUntilStroke") != nil {
                c.parkedOdometerUntilStroke = d.bool(forKey: "VirtualPM5ParkedOdometerUntilStroke")
            }
            // SemperClock-3ylom rig: hold telemetry after each program accept. A bad value REFUSES (prints why, the
            // hold stays off), never clamped or defaulted.
            if d.object(forKey: "VirtualPM5FirstFrameDelaySeconds") != nil {
                let r = Self.resolveFirstFrameDelay(d.string(forKey: "VirtualPM5FirstFrameDelaySeconds"))
                if let why = r.refusal { print("🧪 VPM5 ❌ -VirtualPM5FirstFrameDelaySeconds \(why)") } else { c.firstFrameDelaySeconds = r.seconds }
            }
            // SC-7nqt.2.4: cold mid-piece adoption. Format 'inProgress:500m@165m'.
            if let raw = d.string(forKey: "VirtualPM5InitialState"),
               raw.hasPrefix("inProgress:") {
                let body = raw.dropFirst("inProgress:".count)          // "500m@165m"
                let parts = body.split(separator: "@")
                if parts.count == 2,
                   let target = Int(parts[0].filter(\.isNumber)),
                   let current = Int(parts[1].filter(\.isNumber)),
                   target > 0, current >= 0 {
                    c.initialInProgress = (min(1_000_000, target), min(1_000_000, current))
                } else {
                    print("🧪 VPM5 ⚠️ unparseable -VirtualPM5InitialState '\(raw)' (expected inProgress:<t>m@<c>m)")
                }
            }
            return c
        }
    }

    enum ScriptEvent: Equatable {
        case stop(atPieceSeconds: Double)
        case resume(atPieceSeconds: Double)
        /// SC-7nqt.2.4: mid-workout BLE drop — the manager tears the link down at
        /// `atPieceSeconds` (piece clock) and auto-reconnects `reconnectAfter` seconds
        /// later. The VPM5's firmware `phase` survives the gap (stop() only kills the
        /// timer), so the erg keeps its running piece — exactly like real hardware
        /// during a transient disconnect (SC-eqzh reconnect half / SC-dxsm analog).
        case disconnect(atPieceSeconds: Double, reconnectAfter: Double)
        /// SemperClock-2hpb: the athlete presses Menu/Back on the erg's own keypad at piece second t. The running
        /// piece is gone with NO 0x0039 and the erg drops to a plain Just Row: the shape the app's out-of-band clear
        /// detector watches for (a MODEL of a device report, no capture behind this knob). Refuses t <= 0, a t that
        /// can never fire, and a second press.
        case menu(atPieceSeconds: Double)
        /// SemperClock-b7987: the erg ends the piece the app programmed, EARLY, at piece second t: a type-0x03 or 0x0A
        /// 0x0039 with the PARTIAL distance, the walk any piece end takes. A witness for the app's bank (it does not
        /// cure it) and a MODEL of an END press, no capture behind it. Distance and calorie pieces only: on any other
        /// piece it prints and stays. Refuses t <= 0, a t that can never fire, and a second event. Whether t lands
        /// before the target is unknown at parse, since the app programs the piece later: a piece that ends first prints NOT FIRED.
        case end(atPieceSeconds: Double)
        /// SemperClock-q9jho: an armed piece left unstarted for `afterArmedSeconds` is silently gone — the erg falls back to a
        /// plain armed Just Row (0 m, type 0x01, waitToBegin), no ACK, no 0x0039. A MODEL of the END STATE the b846/b888 tethers
        /// captured after a lost program, not of how it was lost. Once per session; refuses t <= 0 and a second lose@.
        case lose(afterArmedSeconds: Double)

        static func parse(_ spec: String) -> [ScriptEvent] {
            var menuScripted = false
            var endScripted = false
            var loseScripted = false
            return spec.split(separator: ",").compactMap { token in
                let parts = token.split(separator: "@")
                if parts.first == "lose" {
                    guard parts.count == 2, let t = Double(parts[1]), t > 0, t.isFinite, !loseScripted else {
                        print("🧪 VPM5 ❌ script event '\(token)' REFUSED — lose@s needs s > 0 armed seconds, once; no piece is lost (SemperClock-q9jho)")
                        return nil
                    }
                    loseScripted = true
                    return .lose(afterArmedSeconds: t)
                }
                if parts.first == "menu" {
                    guard parts.count == 2, let t = Double(parts[1]), t > 0, t.isFinite, !menuScripted else {
                        print("🧪 VPM5 ❌ script event '\(token)' REFUSED — menu@t needs t > 0 piece seconds, once; that press is not scripted (SemperClock-2hpb)")
                        return nil
                    }
                    menuScripted = true
                    return .menu(atPieceSeconds: t)
                }
                if parts.first == "end" {
                    guard parts.count == 2, let t = Double(parts[1]), t > 0, t.isFinite, !endScripted else {
                        print("🧪 VPM5 ❌ script event '\(token)' REFUSED — end@t needs t > 0 piece seconds, once; no early end is scripted (SemperClock-b7987)")
                        return nil
                    }
                    endScripted = true
                    return .end(atPieceSeconds: t)
                }
                guard parts.count == 2 else { return nil }
                let name = parts[0]
                // disconnect carries a "t:reconnectAfter" tail (reconnectAfter defaults
                // to 8s); stop/resume carry a bare piece-second.
                if name == "disconnect" {
                    let tail = parts[1].split(separator: ":")
                    guard let t = Double(tail[0]) else { return nil }
                    let after = tail.count > 1 ? (Double(tail[1]) ?? 8) : 8
                    return .disconnect(atPieceSeconds: t, reconnectAfter: max(0, after))
                }
                guard let t = Double(parts[1]) else { return nil }
                switch name {
                case "stop": return .stop(atPieceSeconds: t)
                case "resume": return .resume(atPieceSeconds: t)
                default:
                    print("🧪 VPM5 ⚠️ unknown script event '\(token)' (P1 supports stop@/resume@, P2 disconnect@t:after, menu@t, end@t)")
                    return nil
                }
            }
        }
    }

    /// SplitMix64 — deterministic, seedable, replayable.
    private struct SeededRNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Firmware state

    /// The armed/running piece. P1b: distance singles + Just Row;
    /// P2 (SC-7nqt.9/.10): TIME (FIXEDTIME_SPLITS 0x05) + CAL (FIXEDCALORIE_SPLITS 0x0A);
    /// P2 (SC-7nqt.11): native intervals (FIXEDDIST_INTERVAL 0x07).
    private enum Piece {
        case distance(meters: Int)
        case time(seconds: Int)
        case calories(cals: Int)
        case justRow
        /// SC-7nqt.11: `rounds` work intervals of `workMeters` each, separated by
        /// `restSeconds` fixed rest. See "Native intervals" in the header + the
        /// interval arms in advancePhase/wireValues/emitEndOfWorkoutSummary.
        case interval(workMeters: Int, restSeconds: Int, rounds: Int)
    }

    private enum Phase {
        /// No piece: zeros (or post-piece carryover until terminated), state waitToBegin.
        case idle
        /// 1-3 frames still broadcasting the PREVIOUS values (captured in-flight window
        /// after program accept / terminate-from-logged) before `next` takes over.
        case staleWindow(framesLeft: Int, then: PendingTransition)
        /// Programmed, counters zeroed, waiting for the flywheel (athlete startDelay).
        case armed(Piece)
        /// Athlete rowing. Elapsed ticks 1-2 frames before the state byte flips (captured).
        case rowing(Piece)
        /// Target reached: frozen at exactly the target, state 0x0A for `framesLeft`.
        case ended(Piece, framesLeft: Int)
        /// 0x0039 delivered; parked forever at 2Hz, workoutType retained (captured).
        case logged(Piece)
        /// SC-7nqt.11: native-interval REST between work rounds. `framesLeft` counts
        /// down the rest; the FIRST 1-2 frames read workoutState 0x09
        /// (intervalWorkDistanceToRest — occurs in a ~1-2 frame window, raw bytes
        /// UNCAPTURED so modeled), the remainder 0x03 (intervalRest — captured, log16).
        /// Per-interval elapsed + distance FREEZE at the work overshoot; only HR and the
        /// rest countdown (0x0032[13:16]) stay live. Distance resets to 0 on the next work.
        case resting(Piece, framesLeft: Int)
    }

    private enum PendingTransition {
        case arm(Piece)
        case clearToIdle   // terminate-from-logged: zeros, workoutType → 0x01, duration cleared
    }

    private var phase: Phase = .idle
    private var slaveState: CSAFESlaveState = .ready
    /// SemperClock-knzv: the settle oracle SC-oi60 owed, read by a golden here and by a rig from the line
    /// `logSettleOracle` prints. The distance a piece records can look right on an unprogrammed erg, so the proof of
    /// an install is what the wire says: the workout type on 0x0031 byte 6 (0x03 vs 0x01), and the slave state the
    /// last response carried (an offline ACK means the definition did not take).
    private(set) var lastACKSlaveState: CSAFESlaveState?
    var armedWireType: UInt8 { workoutTypeByte }
    private func logSettleOracle() {
        print("🧪 VPM5 📋 SemperClock-knzv settle oracle: wire type 0x\(String(format: "%02X", armedWireType)), last ACK state \(lastACKSlaveState.map { "\($0)" } ?? "none")")
    }
    private var inUseFromEmbeddedGoInUse = false   // SemperClock-2hpb: only that in-use rejects a bare GoInUse
    /// Toggle latch: accepted responses use the FLIPPED value and keep it; rejects
    /// repeat the current value (captured rule, 30/30 responses).
    private var toggleBit = false
    /// One 0x0B flash frame after a terminate that had nothing parked (captured once).
    private var terminateFlashPending = false
    /// SC-o1ur (`-VirtualPM5StuckWorkoutRow`): how many programs have been ACKed-and-ignored so
    /// far. Once it reaches `config.stuckWorkoutRowIgnoreCount`, programming behaves normally.
    private var stuckProgramsAccepted = 0
    /// SemperClock-gx4fl (`-VirtualPM5IgnoreProgramNumber`): programs received since the app started, Just Row included.
    private var programsReceived = 0
    /// SC-o1ur (`-VirtualPM5DirtyOdometer`): true while the boot-time lingering un-terminated
    /// Just Row still holds the workoutRow lock. Programs received while set INSTALL WITHOUT
    /// ZEROING; TERMINATE is ignored; GoFinished clears it (see the Config doc for the
    /// hardware provenance of each rule).
    private var dirtyLinger = false
    /// SC-qv39 (`-VirtualPM5SpindownResidual`): true from the first piece end until the next
    /// resetting-native arm consumes the residual (see the Config doc for the device
    /// provenance). While set, a clearToIdle's zeros re-accrue to the residual so the idle/
    /// stale wire stays continuous with the armed pre-load.
    private var spindownResidualPending = false
    /// SC-qv39: one-shot latch — the residual is applied to exactly ONE arm per launch
    /// (the device night's next arm was CLEAN).
    private var spindownResidualConsumed = false
    /// SC-6qh6 (`-VirtualPM5ParkedOdometerUntilStroke`): the ended piece's odometer, REPORTED on
    /// the wire for the whole armed (waitToBegin) window because a real PM5 does not move its
    /// counter until the first stroke. Set at each piece end, consumed at flywheel start. Only
    /// the wire value is overridden — internal accounting keeps the armed zeros, so the piece
    /// still runs from 0 and every downstream total is unchanged.
    private var parkedOdometerHold: Double?
    /// SC-2rqd (`-VirtualPM5RowDuringRest`): ticks since the athlete last drove the flywheel
    /// inside a running piece. Maintained per-tick (tick()) so the phase walks between pieces
    /// (ended → logged → terminate → idle → armed) never reset the athlete's stroking
    /// continuity — the whole point is that the ATHLETE's behavior is independent of the erg's
    /// program state.
    private var restStrokeQuietTicks = 0
    /// SC-2rqd: rest-stroking exists only BETWEEN pieces — set at the first piece end (or the
    /// first native-interval rest entry), never before, so the pre-workout idle screen stays
    /// quiet and the FIRST arm keeps its normal startDelay wind-up. Written only under the
    /// knob (bit-identical structure when off).
    private var hasEndedAPieceThisSession = false
    /// SC-2rqd: true while the athlete is actively stroking an erg with NO running piece —
    /// between pieces, after the glide-down quiet gap. Drives (a) the nonzero 0x0032
    /// stroke-rate byte while parked/idle/armed (the un-armed flywheel signal SC-eye8's
    /// early-rowing detector keys on) and (b) the immediate flywheel start when a program lands
    /// mid-stroke (the SC-qq4w banking shape). Never true while `.rowing` (the piece engine
    /// owns the athlete there) and never before the session's first piece has ended.
    private var isRestStroking: Bool {
        guard config.rowDuringRest, hasEndedAPieceThisSession else { return false }
        if case .rowing = phase { return false }
        return Double(restStrokeQuietTicks) * 0.5 >= config.rowDuringRestQuietSeconds
    }
    /// SemperClock-iga0j (rig): true while the APP's between-repeat rest runs, set by the mock bullpen driver under
    /// `-MockAthleteStopsAtRepeatCap`. A real athlete stops pulling at "Time!"; without this the emulator rowed the open piece on
    /// through the rest (154.5 m in a 30 s rest, run 20261210-184831). While true, a running piece's clock runs but no metres
    /// accrue and no stroke is emitted, and an armed piece waits unstarted. Default false: every existing scenario is unchanged.
    static var athleteSitsOutAppRest = false
    /// SC-0wi8: true once an offline ACK has wedged the erg. Latched for the rest of the
    /// session — the modelled escape from a wedge is a physical power-cycle, not a command.
    private var wedged = false
    private var wedgedAtDistance: Double = 0
    /// SC-0wi8: an offline ACK has binned a definition on a live piece. Arms (but does not spring)
    /// the wedge — see wedgeOnWalkIntoLivePiece.
    private var definitionBinned = false
    /// Tick at which the definition was binned. The arm is WINDOWED: the consumer's un-park walk
    /// follows its ACK within seconds (≥0.7s between commands, 1.0s before the reprogram; the
    /// rival entry point, the fresh-piece gate timeout, fires at 12s). A latch that stayed armed
    /// indefinitely produced a false wedge minutes later, when a routine SEGMENT_GO_IDLE at a
    /// leg boundary sprang a trap set by a long-resolved ACK.
    private var definitionBinnedAtTick = 0
    /// True while a binned definition can still plausibly be followed by its recovery walk.
    private var binnedArmWindowOpen: Bool {
        definitionBinned && (totalTicks - definitionBinnedAtTick) <= 30   // 15s at 0.5s/tick
    }

    // Live piece values
    private var elapsed: Double = 0          // seconds, piece clock
    private var distance: Double = 0         // meters
    private var frozenElapsed: Double = 0
    private var frozenDistance: Double = 0
    private var lastValues: (elapsed: Double, distance: Double, type: UInt8) = (0, 0, 0x01)
    private var workoutTypeByte: UInt8 = 0x01
    private var durationBytes: (value: Int, type: UInt8) = (0, 0x80)
    /// Piece-internal baseline, snapshotted at flywheel start. Nonzero only for
    /// TIME pieces (which never reset the counters — LOG15/SC-wmoo.1): completion
    /// and the 0x0039 use elapsed/distance RELATIVE to these. Zero for the rest.
    private var pieceStartElapsed: Double = 0
    private var pieceStartDistance: Double = 0
    private var dragFactor: Int = 0
    private var rowingTicks = 0
    /// SemperClock-mwqp2 one-shot log flags for the HR hold window.
    private var hrHoldLogged = false
    private var hrHoldReleaseLogged = false
    /// True while the mwqp2 strap-drop freeze is in effect.
    ///
    /// Keyed on `totalTicks` — the MONOTONIC session clock — deliberately. The first cut keyed it
    /// on `rowingTicks`, which is reset to 0 at every piece/interval start (:1760), so on an
    /// interval fixture the window RE-ARMED once per interval instead of being the single event a
    /// strap drop actually is. Measured: engaged at 110 bpm in interval 1, then interval 2 reset
    /// the clock and `currentHR` and the release logged "resumes from 95 bpm" — a freeze that
    /// unfroze. A real strap drop does not care where the interval boundaries are.
    private var hrHoldActive: Bool {
        guard config.hrHoldSeconds > 0 else { return false }
        let sessionSeconds = Double(totalTicks) * 0.5
        return sessionSeconds >= config.hrHoldAtSeconds
            && sessionSeconds < config.hrHoldAtSeconds + config.hrHoldSeconds
    }
    /// SemperClock-5d22: inside the strap relay's gap. `totalTicks`, for the reason `hrHoldActive` documents.
    private var hrGapActive: Bool {
        guard config.hrGapEndSeconds > 0 else { return false }
        let sessionSeconds = Double(totalTicks) * 0.5
        return sessionSeconds >= config.hrGapStartSeconds && sessionSeconds < config.hrGapEndSeconds
    }
    private var hrGapLogged = false
    private var hrGapReleaseLogged = false
    private func logHRGapTransition() {
        if hrGapActive, !hrGapLogged {
            hrGapLogged = true
            logTransition("SemperClock-5d22 HR GAP engaged at \(Double(totalTicks) * 0.5)s of session time — no belt on 0x0032[6] / FTMS[16] until \(config.hrGapEndSeconds)s")
        } else if !hrGapActive, hrGapLogged, !hrGapReleaseLogged {
            hrGapReleaseLogged = true
            logTransition("SemperClock-5d22 HR GAP released at \(Double(totalTicks) * 0.5)s — live HR reads \(Int(currentHR)) bpm")
        }
    }
    private var armedTicks = 0
    /// SemperClock-n8e4 (`-VirtualPM5StepOffSeconds`): the tick at which the stepped-off athlete is back on the erg —
    /// set at each piece end, cleared by the flywheel start it held. nil = on the erg (always nil with the knob off).
    private var stepOffUntilTick: Int?
    /// SemperClock-3ylom rig (`-VirtualPM5FirstFrameDelaySeconds`): the tick until which no telemetry notify is sent
    /// after a program accept. nil = sending (always nil with the knob off).
    private var telemetryHeldUntilTick: Int?
    private var telemetryHeld: Bool { telemetryHeldUntilTick.map { totalTicks < $0 } ?? false }
    /// SemperClock-n8e4: one "armed, athlete still off" line per wait, not one per tick.
    private var stepOffWaitAnnounced = false

    /// SemperClock-n8e4: the athlete leaves the erg for `stepOffSeconds` (no-op with the knob off).
    private func athleteStepsOff(after why: String) {
        guard config.stepOffSeconds > 0 else { return }
        stepOffUntilTick = totalTicks + Int((config.stepOffSeconds / 0.5).rounded(.up))
        stepOffWaitAnnounced = false
        print("🧪 VPM5 🚶 athlete STEPS OFF the erg for \(String(format: "%.1f", config.stepOffSeconds))s after \(why) — an armed piece waits for them (SemperClock-n8e4)")
    }
    private var scriptStopped = false
    /// SC-7nqt.11 native-interval (0x07) state. `intervalRoundsRemaining` counts DOWN
    /// from the programmed round count (0x18 SET_WORKOUTINTERVALCOUNT). Per-interval
    /// `elapsed`/`distance` reset each work start (log16), so the WIRE totalWorkDistance
    /// (0x0031[11:13]) rides `intervalCumulativeMeters` (monotonic across rounds:
    /// 250→518→771 captured) and the summary rides `intervalTotalElapsed` (whole-session
    /// incl. rest — the interval 0x0039 body is uncaptured, so this is a modeling choice).
    private var intervalRestSeconds = 0
    private var intervalRoundsRemaining = 0
    private var intervalRestFramesTotal = 0
    private var intervalCumulativeMeters: Double = 0
    private var intervalTotalElapsed: Double = 0
    /// SC-fadm: WORK-only interval elapsed (increments in `.rowing` only, NOT `.resting`).
    /// The real 0x0039 interval summary rides work-only time (206.7s captured for a
    /// 3×250m/0:30 piece), not the whole-session clock `intervalTotalElapsed` (which
    /// includes rest and rides the WIRE elapsed instead).
    private var intervalWorkElapsed: Double = 0
    /// SC-fadm: whole-PIECE calorie + average-watt accumulators for the 0x003A / 0x0033
    /// additional-summary frames. Survive per-interval resets (energyKcal zeroes each
    /// work round); reset only at arm (resetPieceCounters).
    private var pieceEnergyTotal: Double = 0
    private var pieceWattSum: Double = 0
    private var pieceWattSamples: Int = 0
    /// P2a: pre-rendered 0x0039s (bytes + official log line captured at end-walk
    /// time) waiting out their post-logged tick countdowns. FIFO — a piece ending
    /// inside another's hold window queues behind it instead of overwriting it
    /// (the erg's log memory holds every piece). Survives TERMINATE — hardware
    /// delivers late summaries after the app has moved on, which is exactly the
    /// race these knobs pin.
    private var pendingSummaries: [(data: Data, additional: Data, official: String, ticksLeft: Int)] = []  // SC-fadm: +0x003A
    /// P2c: tick countdown from the app piece's summary delivery to the athlete
    /// keying the cooldown; one-shot latch so the cooldown's own summary can't
    /// re-arm it.
    private var cooldownTicksUntilKeyed: Int?
    private var cooldownFired = false
    private var cooldownImmediateFired = false   // SemperClock-ypaqi: one-shot
    /// P2c walk-over: ~10s of CONTINUOUS parked erg before the athlete keys.
    private let cooldownWalkOverTicks = 20

    // Athlete engine accumulators
    private var currentPace: Double = 120
    /// SC-mib2: log-noise guard only — announced once per SESSION, not once per piece, so an
    /// interval workout (where `elapsed` restarts each piece and each piece therefore kicks)
    /// prints one line rather than one per interval.
    private var finishKickAnnounced = false
    /// SC-us0r: odometer at the previous stroke, for 0x0035's per-stroke distance field.
    private var lastStrokeDistance: Double = 0
    /// SC-3wbx: log-noise guard — recovery is announced once per session, not once per tick.
    private var hrRecoveryAnnounced = false
    private var avgPaceAccumulator: Double = 0
    private var paceSamples: Int = 0
    private var strokeCount: Int = 0
    private var strokePhaseTicks = 0
    private var energyKcal: Double = 0
    private var currentHR: Double = 0
    private var totalTicks = 0               // virtual session clock (0.5s per tick)

    private var config: Config
    private var rng: SeededRNG
    private let emit: (CBUUID, Data) -> Void
    /// SC-7nqt.2.4: invoked (main queue) when a `disconnect@` script event fires, with
    /// the reconnect delay. The manager tears the virtual link down and re-scans after
    /// the delay. nil unless a disconnect event is scripted, so the seam is inert on
    /// device / without -VirtualPM5Script.
    private let onDisconnectRequest: ((TimeInterval) -> Void)?
    private var teardownWalkActive = false   // SemperClock-knzv
    private var scriptDisconnectFired = false
    private var scriptMenuFired = false
    private var scriptEndFired = false
    private var scriptLoseFired = false        // SemperClock-q9jho
    private var loggedParkEchoPending = false  // SemperClock-q9jho
    private var accumulator = CSAFEResponseAccumulator()
    private var tickTimer: Timer?
    public private(set) var isChannelOpen = false

    /// True when the launch requested the virtual erg. Callers additionally gate
    /// instantiation on #if targetEnvironment(simulator) — the virtual erg must
    /// never mask a real PM5 on a physical device.
    public static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-VirtualPM5")
    }

    public init(config: Config = Config.fromLaunchArguments(),
         emit: @escaping (CBUUID, Data) -> Void,
         onDisconnectRequest: ((TimeInterval) -> Void)? = nil) {
        self.config = config
        self.rng = SeededRNG(state: config.seed)
        self.emit = emit
        self.onDisconnectRequest = onDisconnectRequest
        // SemperClock-p9h7z: a REFUSED pace request is announced on the same line that reports the
        // effective one. The old line printed only `pace=120s/500m` — true, and silent about the
        // fact that a different pace had been asked for and dropped.
        if let refused = config.refusedPaceRequest {
            print("🧪 VPM5 ⚠️ -VirtualPM5Pace \(refused) is OUTSIDE the valid band (60 < pace < 600 s/500m) — IGNORED. Rowing at \(config.paceSecondsPer500)s/500m instead. This run is NOT the pace you asked for. (SemperClock-p9h7z)")
        }
        print("🧪 VPM5 session start seed=\(config.seed) pace=\(config.paceSecondsPer500)s/500m spm=\(config.strokeRate) hr=\(config.hrStart)-\(config.hrPeak) strap=\(config.strapPresent) startDelay=\(config.startDelay)s script=\(config.script) hrRecovery=\(config.hrRecoveryRestingBPM > 0 ? "\(config.hrRecoveryRestingBPM)bpm/tau\(Int(config.hrRecoveryTau))s" : "off") kick=\(config.finishKickPace > 0 ? "\(config.finishKickPace)s@\(config.finishKickAfterSeconds)s" : "off") stepOff=\(config.stepOffSeconds > 0 ? String(format: "%.1fs", config.stepOffSeconds) : "off") hrGap=\(config.hrGapEndSeconds > 0 ? "\(config.hrGapStartSeconds)-\(config.hrGapEndSeconds)s" : "off")")
        if config.initialOdometerMeters > 0 {
            // P2b: leftover values from an earlier bout, visible in the idle 0x0031
            // stream and through the program-accept stale window until armed zeros
            // land. Elapsed derived from base pace — deterministic, plausible.
            distance = Double(config.initialOdometerMeters)
            elapsed = Double(config.initialOdometerMeters) / 500.0 * config.paceSecondsPer500
            print("🧪 VPM5 🧳 initial odometer: \(config.initialOdometerMeters)m leftover (elapsed \(String(format: "%.1f", elapsed))s) — stale until a program's zeros land; JustRow resets at entry")
        }
        if config.summaryDelaySeconds > 0 {
            print("🧪 VPM5 ⏲️ summary delay armed: 0x0039 held \(config.summaryDelaySeconds)s past workoutLogged")
        }
        if config.summaryNeverArrives {
            print("🧪 VPM5 🕳️ summary-never-arrives ARMED (SC-7xs4): every piece is LOGGED on the erg but NEITHER its 0x0039 NOR its paired 0x003A is ever delivered\(config.summaryDelaySeconds > 0 ? " — composed with the \(config.summaryDelaySeconds)s hold, so each summary waits out the delay and is then dropped" : "")")
        } else if config.additionalSummaryNeverArrives {
            print("🧪 VPM5 🕳️ additional-summary-never-arrives ARMED (SC-7xs4): the 0x0039 lands normally, its paired 0x003A never does — splitCount/averageWatts/calories/restTime cannot merge")
        }
        if config.cooldownImmediateMeters > 0 {
            print("🧪 VPM5 🧊 COOLDOWN-IMMEDIATE ARMED (SemperClock-ypaqi): \(String(format: "%.2f", config.cooldownImmediateGapSeconds))s after a distance piece ends, one new Just Row frame at \(config.cooldownImmediateMeters)m")
        }
        if config.cooldownPieceMeters > 0 {
            print("🧪 VPM5 🧊 cooldown piece armed: athlete will key \(config.cooldownPieceMeters)m after the app piece logs")
        }
        if ProcessInfo.processInfo.arguments.contains("-VirtualPM5PreArmRace") {
            print("🧪 VPM5 🔒 9ir8 pre-arm-race lock scenario armed")
        }
        if config.rowDuringRest {
            print("🧪 VPM5 🚣 row-during-rest armed (SC-2rqd): athlete resumes stroking \(String(format: "%.1f", config.rowDuringRestQuietSeconds))s after each piece ends and never stops through rest — SR stays live on 0x0032 while un-armed/parked, a program landing mid-stroke flywheel-starts IMMEDIATELY (no startDelay)")
        }
        if config.parkedOdometerUntilStroke {
            print("🧪 VPM5 🅿️ parked-odometer-until-stroke ON (SC-6qh6, DEVICE 2026-08-16): an armed piece parked at waitToBegin reports the PREVIOUS piece's odometer — only the first stroke moves the counter. A correctly-armed erg therefore emits NO fresh sub-50m frame while stationary; a consumer whose fresh-piece gate walks on that timeout tears down an erg that was already armed")
        }
        if config.spindownResidual {
            print("🧪 VPM5 🌀 spindown-residual armed (SC-qv39): after the FIRST piece end, ~\(config.spindownResidualMeters)m of flywheel residual outlives the teardown; the next resetting-native install is accepted ONTO it (counter pre-load, NO reset ever; one-shot). ERG DAY 2026-08-14 d=19.8 truth")
        }
        if let seed = config.initialInProgress {
            // SC-7nqt.2.4: boot ALREADY rowing a distance piece the app never armed
            // (cold adoption). Mirror the .armed→.rowing setup for a distance program:
            // 0x03 workout type, distance duration, slave inUse, phase .rowing. A
            // freshly-programmed piece from the app is then refused (piece active).
            workoutTypeByte = 0x03
            durationBytes = (seed.targetMeters, 0x80)
            distance = Double(seed.currentMeters)
            elapsed = Double(seed.currentMeters) / 500.0 * config.paceSecondsPer500
            pieceStartElapsed = 0
            pieceStartDistance = 0
            rowingTicks = 3          // past the drag-factor settle so the stream reads established
            dragFactor = 122
            currentHR = Double(config.hrStart)   // established HR, not a cold 0 (→ HR-of-1 artifact)
            slaveState = .inUse
            phase = .rowing(.distance(meters: seed.targetMeters))
            print("🧪 VPM5 🎬 initial state: mid-piece adoption — rowing \(seed.currentMeters)/\(seed.targetMeters)m already in progress (elapsed \(String(format: "%.1f", elapsed))s); the app's own program will be refused as piece-active")
        }
        if config.dirtyOdometer, config.initialInProgress == nil {
            // SC-o1ur attempt 6: boot as a LINGERING UN-TERMINATED JUST ROW (b888 pre-arm shape).
            // The athlete rowed <m> meters and stepped off: distance frozen (scriptStopped
            // suppresses the athlete engine; the next real arm's resetPieceCounters clears it),
            // piece clock still ticking, state byte 0x01 workoutRow from the first frame
            // (rowingTicks past the pre-flip window), slave inUse (a live-but-idle Just Row).
            workoutTypeByte = 0x01
            durationBytes = (0, 0x80)
            distance = Double(config.dirtyOdometerMeters)
            elapsed = distance / 500.0 * config.paceSecondsPer500
            pieceStartElapsed = 0
            pieceStartDistance = 0
            rowingTicks = 3
            dragFactor = 122
            slaveState = .inUse
            scriptStopped = true
            dirtyLinger = true
            phase = .rowing(.justRow)
            print("🧪 VPM5 🧳 DIRTY ODOMETER: lingering un-terminated Just Row at \(config.dirtyOdometerMeters)m (workoutRow, athlete stepped off — distance frozen, clock ticking). Typed programs will INSTALL WITHOUT ZEROING, TERMINATE will be IGNORED, GoFinished ends the linger (SC-o1ur b888 model)")
        }
    }

    // MARK: - Lifecycle

    public func open() {
        isChannelOpen = true
        print("🧪 VPM5 channel open (serial \(Self.virtualSerialNumber) virtual)")
    }

    public func startTicking() {
        guard tickTimer == nil else { return }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        print("🧪 VPM5 notification stream started (0.5s cadence)")
    }

    public func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        isChannelOpen = false
        print("🧪 VPM5 stopped")
    }

    // MARK: - CSAFE server (inbound commands from the app)

    /// Receives one BLE write chunk (≤20 bytes); reassembles by frame flags exactly
    /// like PM firmware, then interprets each complete frame.
    public func receive(chunk: Data) {
        for frame in accumulator.append(chunk) {
            interpret(frame)
        }
    }

    private func interpret(_ frame: [UInt8]) {
        let hex = frame.map { String(format: "%02X", $0) }.joined(separator: " ")
        // The accumulator emits complete on-wire frames (F1 ... F2); decodeFrame
        // validates flags + stuffing + checksum, exactly like PM firmware would.
        guard let contents = CSAFEFrameCodec.decodeFrame(frame) else {
            print("🧪 VPM5 ⚠️ undecodable command frame (bad checksum/stuffing): \(hex)")
            respond(reject: true, echo: [])
            return
        }
        print("🧪 VPM5 📥 cmd: \(hex)")
        route(contents)
    }

    private func route(_ contents: [UInt8]) {
        guard let first = contents.first else { return }

        // SC-0wi8: a wedged erg still TALKS — it ACKs the control layer so the app has no
        // transport-level signal anything is wrong — but the state-changing escapes GoFinished
        // (0x86) and GoIdle (0x82) no longer move it. This is what turns SC-oi60's recovery walk
        // (GoFinished → GoIdle → TERMINATE → reprogram) into a sequence of polite no-ops against a
        // live piece. TERMINATE (routed separately) is handled in handleTerminate().
        // SC-0wi8: GoIdle (0x82) into a live piece whose definition was just binned is THE
        // destructive step — hardware truth #3, the User ID screen yank, with the reprogram then
        // installing-then-erasing. GoFinished (0x86) is deliberately NOT a wedge trigger: the app
        // sends a routine SEGMENT_GO_FINISHED at every segment teardown, and on hardware 0x86 from
        // a live workoutRow is simply REJECTED (2026-08-14 tether :1229, F1 19 19; SemperClock-zm5vr).
        // Modelling it as destructive produced exactly that false positive — a wedge fired by
        // normal choreography AFTER the fix had already saved the piece.
        if config.offlineACKWhileRowing, first == 0x86 || first == 0x82 {
            let live: Bool = { if case .rowing = phase { return true }; return false }()
            let springs = (first == 0x82) && binnedArmWindowOpen && live
            if wedged || springs {
                if springs { wedgeOnWalkIntoLivePiece("GoIdle") }
                respond(reject: false, echo: [])
                print("🧪 VPM5 🧱 0x\(String(format: "%02X", first)) ACKed but IGNORED — erg is WEDGED (SC-0wi8)")
                return
            }
        }

        switch first {
        case 0x76:
            routeProprietary(contents)
        case 0x87:
            routePublicCombined(contents)
        case 0x86: // GoFinished — rejected unless inUse (17/17 captured)
            // SC-o1ur: in the stuck-workoutRow scenario the app sends GoFinished to END a live
            // piece before terminating it. Spec-legal, and modelled ONLY under the harness flag;
            // CAPTURED on hardware since — real firmware REJECTED it (2026-08-14 tether :1229,
            // F1 19 19; SemperClock-zm5vr), so the accepting branch is a model, not a truth.
            // SC-o1ur (`-VirtualPM5DirtyOdometer`): GoFinished ENDS the lingering Just Row — the
            // OPTIMISTIC escape the un-park walk was written against. The device took the other
            // branch: GoFinished REJECTED, then GoIdle → TERMINATE → settled at waitToBegin → a
            // clean next arm, 2 of 2 walks (tether :1214-:1330, :20497-:20583). Counters CARRY OVER into the idle park — a Just Row
            // has no 0x0039 to emit — and the next program's armed zeros finally clear them.
            // SC-o1ur review (`-VirtualPM5DirtyOdometerRejectGoFinished`): the PESSIMISTIC
            // firmware branch — GoFinished from the lingering workoutRow is REJECTED outright
            // (proper CSAFE reject status; per the flip-on-accept toggle rule the toggle does
            // NOT flip) and the linger holds. The consumer's walk must degrade to GoIdle →
            // TERMINATE (both control-ACKed, engine-ignored here) and fail LOUDLY via the
            // settled-gate ceiling + fresh-gate refusal + ARM-ODOMETER DIRTY — never via a
            // retry chain landing a program mid-teardown.
            if dirtyLinger, config.dirtyOdometerRejectGoFinished {
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ GoFinished REJECTED — dirty-linger holds workoutRow (-VirtualPM5DirtyOdometerRejectGoFinished pessimistic 0x86 model; linger unchanged)")
                return
            }
            if dirtyLinger, slaveState == .inUse {
                dirtyLinger = false
                slaveState = .finished
                respond(reject: false, echo: [])
                phase = .idle
                logTransition("GoFinished accepted — lingering Just Row ENDED (carryover \(String(format: "%.1f", distance))m parked idle; SC-o1ur dirty-linger model only — the device REJECTS this (2026-08-14 tether))")
                return
            }
            // SC-lnp1 (`-VirtualPM5IgnoreTerminateAtWorkoutRow`): GoFinished from a LIVE piece
            // is REJECTED — DEVICE-CONFIRMED 2026-08-14 (F1 19 19, SC-o1ur attempt six; every
            // earlier captured ACCEPTED 0x86 was inUse-parked). Toggle repeats per the
            // flip-on-accept rule. The consumer's walk must survive this reject (suppressed,
            // no retry chain) and degrade to GoIdle → TERMINATE.
            if config.ignoreTerminateAtWorkoutRow, case .rowing = phase {
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ GoFinished REJECTED — live workoutRow (-VirtualPM5IgnoreTerminateAtWorkoutRow; ERG DAY 2026-08-14 device truth)")
                return
            }
            if config.stuckWorkoutRow, pieceActiveRejectsPrograms {
                slaveState = .finished
                respond(reject: false, echo: [])
                if case .rowing(let piece) = phase {
                    endPiece(piece, note: "GoFinished on a LIVE piece → ended (-VirtualPM5StuckWorkoutRow model only — the device REJECTS this (2026-08-14 tether))")
                } else {
                    logTransition("GoFinished accepted on a live-but-not-rowing phase (-VirtualPM5StuckWorkoutRow model)")
                }
                return
            }
            if slaveState == .inUse {
                slaveState = .finished
                respond(reject: false, echo: [])
                logTransition("GoFinished accepted (inUse → finished)")
            } else {
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ GoFinished rejected (slave \(slaveState))")
            }
        case 0x82: // GoIdle — accept from ready/inUse/finished → idle; reject when already parked
            // SC-lnp1 (`-VirtualPM5IgnoreTerminateAtWorkoutRow`): GoIdle at a LIVE piece IS
            // honored — DEVICE-CONFIRMED 2026-08-14: GoIdle → TERMINATE from workoutRow
            // settles the erg to waitToBegin and the next program arms CLEAN d=0.0. Model:
            // GoIdle ends-and-parks the live piece FROZEN (carryover values, state 0x0C, NO
            // 0x0039 — the piece never completed); the follow-up TERMINATE then arrives at the
            // parked `.logged` phase and zeroes via the captured terminate-from-logged walk.
            // GoIdle alone deliberately does NOT zero — the proven cadence is the pair.
            if config.ignoreTerminateAtWorkoutRow, case .rowing(let piece) = phase {
                frozenElapsed = elapsed
                frozenDistance = distance
                slaveState = .idle
                if config.rowDuringRest { hasEndedAPieceThisSession = true }  // SC-2rqd parity with endPiece
                phase = .logged(piece)
                respond(reject: false, echo: [])
                logTransition("GoIdle HONORED on live piece → parked frozen (carryover \(String(format: "%.1f", distance))m, 0x0C, no 0x0039; -VirtualPM5IgnoreTerminateAtWorkoutRow, ERG DAY 2026-08-14 device truth)")
                return
            }
            switch slaveState {
            case .ready, .inUse, .finished:
                slaveState = .idle
                respond(reject: false, echo: [])
                logTransition("GoIdle accepted (→ idle)")
            default:
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ GoIdle rejected (slave \(slaveState))")
            }
        case 0x85: // GoInUse (Just Row follow-up)
            // SemperClock-2hpb: a tripwire. Real firmware rejected the follow-up to a frame that already ended in
            // GoInUse (SC-pxq6's notes; no capture kept), so that one shape rejects and the state stays. Every other
            // bare GoInUse is accepted, unmeasured on any erg: after a Just Row it may be the real activation.
            if slaveState == .inUse, inUseFromEmbeddedGoInUse {
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ bare GoInUse rejected: this frame's in-use came from an embedded GoInUse (SemperClock-2hpb)")
            } else {
                slaveState = .inUse
                inUseFromEmbeddedGoInUse = false
                respond(reject: false, echo: [])
            }
        case 0x80: // GETSTATUS probe
            respond(reject: false, echo: [])
        default:
            print("🧪 VPM5 ⚠️ unhandled command 0x\(String(format: "%02X", first)) — ACKed")
            respond(reject: false, echo: [])
        }
    }

    /// 0x76 wrapper: SET_WORKOUTTYPE/WORKOUTDURATION/SPLITDURATION/CONFIGURE/SCREENSTATE.
    private func routeProprietary(_ contents: [UInt8]) {
        // contents = [0x76, byteCount, sub...]
        guard contents.count >= 3 else { respond(reject: true, echo: []); return }
        let sub = Array(contents.dropFirst(2))

        // Standalone TERMINATE: 76 04 13 02 01 02
        if sub.count == 4, sub[0] == 0x13, sub[2] == 0x01, sub[3] == 0x02 {
            respond(reject: false, echo: [0x76, 0x01, 0x13])
            handleTerminate()
            return
        }

        // Parse subcommands: id, len, payload
        var ids: [UInt8] = []
        var workoutType: UInt8?
        var durationType: UInt8?
        var durationValue = 0
        var restSeconds = 0     // SC-7nqt.11: id 0x04 SET_RESTDURATION (native intervals)
        var rounds = 0          // SC-7nqt.11: id 0x18 SET_WORKOUTINTERVALCOUNT
        var i = 0
        while i + 1 < sub.count {
            let id = sub[i]
            let len = Int(sub[i + 1])
            let payload = Array(sub.dropFirst(i + 2).prefix(len))
            ids.append(id)
            if id == 0x01, let t = payload.first { workoutType = t }
            if id == 0x03, payload.count == 5 {
                durationType = payload[0]
                durationValue = payload.dropFirst().reduce(0) { ($0 << 8) | Int($1) }  // u32 MSB-first
            }
            // SET_RESTDURATION is len-2 MSB-first, 1s units (CSAFEProtocol:315/340).
            if id == 0x04, payload.count == 2 { restSeconds = (Int(payload[0]) << 8) | Int(payload[1]) }
            // SET_WORKOUTINTERVALCOUNT is len-1 (trace-derived; the erg actually IGNORES it
            // and runs unbounded — we honor it for a clean self-terminating summary).
            if id == 0x18, let r = payload.first { rounds = Int(r) }
            i += 2 + len
        }

        // SC-o1ur: the accepted-but-never-arming failure. Checked BEFORE the reject gate —
        // on the real device the frame was NOT rejected, which is exactly what made it lethal
        // (no reject means the app's retry safety net never fires either).
        if workoutType != nil, stuckProgramsAccepted < config.stuckWorkoutRowIgnoreCount {
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            stuckProgramsAccepted += 1
            print("🧪 VPM5 🪤 STUCK-WORKOUTROW: program #\(stuckProgramsAccepted)/\(config.stuckWorkoutRowIgnoreCount) ACCEPTED but NOT armed — counters untouched, phase unchanged, no fresh <50m frame will be emitted (SC-o1ur real-firmware signature). The consumer's fresh-piece gate must now time out and recover.")
            return
        }

        // SemperClock-gx4fl: the same failure for one program, by its number. The number is printed for every program, so a
        // run that ignored the wrong one can be told from a run that showed no fault.
        if workoutType != nil, config.ignoredProgramNumber > 0 {
            programsReceived += 1
            print("🧪 VPM5 🔢 program number \(programsReceived), type 0x\(String(format: "%02X", workoutType ?? 0)), duration \(durationValue) (SemperClock-gx4fl rig)")
            if programsReceived == config.ignoredProgramNumber {
                respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
                print("🧪 VPM5 🪤 program number \(programsReceived) IGNORED: ACKed, NOT armed — counters stay at \(Int(energyKcal)) cal (SemperClock-gx4fl rig)")
                return
            }
        }

        // SC-o1ur (`-VirtualPM5DirtyOdometer`): a typed program landing on the lingering
        // un-terminated Just Row is ACKed and INSTALLED — the 0x0031 workoutType flips to the
        // programmed type — but the odometer is NOT zeroed and the phase stays workoutRow
        // (b888 L1847: "type=0x03 state=0x01 dist=80.0m"). No fresh sub-50m frame will ever be
        // emitted, so the consumer must either have un-parked FIRST (the fix) or its
        // fresh-piece gate times out onto the dirty meters (the bug).
        if let t = workoutType, t != 0x01, dirtyLinger {
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            workoutTypeByte = t
            if let dt = durationType { durationBytes = (durationValue, dt) }
            print("🧪 VPM5 🧳 DIRTY-LINGER: program (type 0x\(String(format: "%02X", t)), duration \(durationValue)) INSTALLED onto the un-terminated Just Row — odometer stays \(String(format: "%.1f", distance))m, phase stays workoutRow, NO fresh sub-50m frame will come (SC-o1ur b888 L1847 model)")
            return
        }

        if let t = workoutType, eraseProgramLandingMidWalk(wireType: t, echo: [0x76, UInt8(ids.count)] + ids) { return }

        // Captured firmware truth: programming during an ACTIVE piece → F1 99 reject
        // (all piece types, BOTH dialects — see pieceActiveRejectsPrograms).
        if workoutType != nil, pieceActiveRejectsPrograms {
            rejectProgramPieceActive()
            return
        }

        switch workoutType {
        case 0x03 where durationType == 0x80: // FIXEDDIST_SPLITS
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            acceptProgram(.distance(meters: durationValue))
        case 0x05 where durationType == 0x00: // FIXEDTIME_SPLITS (LOG15:16046-16049)
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            acceptProgram(.time(seconds: durationValue / 100))  // wire value is 0.01s units
        case 0x0A where durationType == 0x40: // FIXEDCALORIE_SPLITS (LOG11:129316+)
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            acceptProgram(.calories(cals: durationValue))       // raw cals, unscaled
        case 0x01: // JustRow (proprietary)
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            acceptJustRow()
        case 0x07 where durationType == 0x80: // FIXEDDIST_INTERVAL (SC-7nqt.11; log16 piece #9)
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
            // INTERVALCOUNT (0x18) is echo-accepted above; the REAL erg then IGNORES it and
            // runs UNBOUNDED (the captured "zombie 4th interval" past a programmed count of 3).
            // We model a COUNT-HONORING end (design.md's "flagged counterfactual") so the piece
            // self-terminates into ONE clean 0x0039 — the app completes counter-driven
            // regardless. Default to 1 round if 0x18 was absent (2-arg spec-vector frame).
            acceptProgram(.interval(workMeters: durationValue,
                                    restSeconds: restSeconds,
                                    rounds: max(1, rounds)))
        default:
            respond(reject: false, echo: [0x76, UInt8(ids.count)] + ids)
        }
    }

    /// Public combined frames start with GoReady 0x87: SETHORIZONTAL (accepted ≥500m),
    /// SETTWORK (always rejected — firmware truth), SETUSERCFG1 Just Row, SETCALORIES
    /// (ACK-then-ignore — firmware truth).
    private func routePublicCombined(_ contents: [UInt8]) {
        let body = Array(contents.dropFirst())
        // The captured mid-piece F1 99 was itself a PUBLIC re-program (`F1 87 21 …`
        // during the mid-piece reconnect, pm5-older-logs-truths §attach-mid-piece):
        // the reject gate applies to this dialect's program frames identically.
        // SC-o1ur (`-VirtualPM5DirtyOdometer`): public-dialect ≥500m SETHORIZONTAL onto the
        // lingering Just Row — same install-without-zeroing model as the proprietary branch.
        if let first = body.first, first == 0x21, dirtyLinger, body.count >= 5 {
            let meters = Int(body[2]) | (Int(body[3]) << 8)
            if meters >= Self.pm5MinProgrammableDistance {
                respond(reject: false, echo: [])
                workoutTypeByte = 0x03
                durationBytes = (meters, 0x80)
                print("🧪 VPM5 🧳 DIRTY-LINGER: public SETHORIZONTAL \(meters)m INSTALLED onto the un-terminated Just Row — odometer stays \(String(format: "%.1f", distance))m, phase stays workoutRow (SC-o1ur b888 model)")
                return
            }
        }
        if body.first == 0x21, eraseProgramLandingMidWalk(wireType: 0x03, echo: []) { return }
        if let first = body.first, first == 0x21 || first == 0x1A, pieceActiveRejectsPrograms {
            rejectProgramPieceActive()
            return
        }
        if body.count >= 5, body[0] == 0x21 { // SETHORIZONTAL dist u16LE + unit
            let meters = Int(body[2]) | (Int(body[3]) << 8)
            if meters < Self.pm5MinProgrammableDistance {
                // Min-split artifact: split-less public frame under 500m is rejected.
                respond(reject: true, echo: [])
                print("🧪 VPM5 ❌ public SETHORIZONTAL \(meters)m rejected (sub-500m min-split artifact)")
                return
            }
            respond(reject: false, echo: [])
            slaveState = .inUse   // frame ends in GoInUse
            inUseFromEmbeddedGoInUse = true
            acceptProgram(.distance(meters: meters))
            return
        }
        if body.count >= 1, body[0] == 0x20 { // SETTWORK — dead on this firmware
            respond(reject: true, echo: [])
            print("🧪 VPM5 ❌ public SETTWORK rejected (firmware truth: F1 91-class)")
            return
        }
        if body.count >= 1, body[0] == 0x23 { // SETCALORIES — silently ignored
            respond(reject: false, echo: [])
            print("🧪 VPM5 ⚠️ public SETCALORIES ACKed and IGNORED (firmware truth) — no target armed")
            return
        }
        if body.count >= 2, body[0] == 0x1A { // SETUSERCFG1 wrapper (public Just Row)
            respond(reject: false, echo: [])
            acceptJustRow()
            return
        }
        respond(reject: false, echo: [])
    }

    /// Captured firmware truth (F1 99, both dialects): programming during an ACTIVE
    /// piece is rejected. Active = .rowing PLUS the 3-4-frame workoutEnd walk
    /// (.ended) — accepting there would replace the phase before the ended→logged
    /// transition emits the 0x0039, and hardware delivers the official for EVERY
    /// completed piece (pm5-older-logs-truths §4). NOT .armed: captured programs
    /// were accepted from inUse (a 60s program overrode a pending 1000m mid-inUse).
    private var pieceActiveRejectsPrograms: Bool {
        switch phase {
        case .rowing, .ended, .resting: return true  // .resting: mid-interval, programs reject (F1 99)
        default: return false
        }
    }

    /// SemperClock-knzv: a program landing in the teardown walk. The erg takes it at the CSAFE layer but with an offline
    /// ACK (not a reject: the app reads .ok and has only the state to go on), byte 6 flips to the programmed type, and the
    /// walk's end at `.clearToIdle` erases it. Returns false when no walk is running, so the normal routes apply.
    private func eraseProgramLandingMidWalk(wireType: UInt8, echo: [UInt8]) -> Bool {
        guard teardownWalkActive else { return false }
        let previous = slaveState
        slaveState = .offline
        respond(reject: false, echo: echo)
        slaveState = previous
        lastValues.type = wireType
        logTransition("SemperClock-knzv program landed MID-WALK: type 0x\(String(format: "%02X", wireType)) on the wire, offline ACK, the rearm will erase it")
        return true
    }

    private func rejectProgramPieceActive() {
        // SC-0wi8: under the offline-ACK model this same arrival is ACKed .ok/.offline and
        // wedges the erg instead of cleanly rejecting. Only while genuinely ROWING — a program
        // landing in `.ended`/`.resting` keeps the captured F1 99 reject.
        if config.offlineACKWhileRowing, case .rowing = phase {
            wedgeOnOfflineACK()
            return
        }
        respond(reject: true, echo: [])
        print("🧪 VPM5 ❌ program rejected — piece active (captured F1 99)")
    }

    /// SC-0wi8: ACK the program at the CSAFE layer with slaveState `.offline` (the app reads
    /// prevFrameStatus `.ok`, so no reject, no retry — it must infer the loss from the state
    /// alone) and BIN the definition. The erg then wedges: counters stop advancing, the clock
    /// keeps running, pace leaves the plausibility window, and the escape commands stop working.
    private func wedgeOnOfflineACK() {
        let previous = slaveState
        slaveState = .offline
        respond(reject: false, echo: [])
        slaveState = previous
        // CAUSALITY (matters for testing the FIX, not just the bug): the offline ACK alone does
        // NOT wedge the erg — it only bins the definition. The wedge is caused by what the
        // consumer does NEXT, i.e. driving the GoFinished → GoIdle → TERMINATE → reprogram
        // un-park walk into a still-live piece (GoIdle yanks the athlete to the User ID screen,
        // the reprogram installs-then-erases). Modelling the wedge on the ACK instead would make
        // a correct fix look ineffective here: the guard suppresses the WALK, and an ACK-triggered
        // wedge would fire anyway. So this only arms the trap; walkCommandOnLivePiece() springs it.
        guard !definitionBinned else {
            print("🧪 VPM5 ⚠️ another program frame ACKed .offline on a live piece — still binning it")
            return
        }
        definitionBinned = true
        definitionBinnedAtTick = totalTicks
        logTransition("program ACKed .ok with slaveState=offline on a LIVE piece → definition BINNED (SC-0wi8). Erg is NOT yet wedged: it wedges only if the consumer now drives its un-park walk into this live piece.")
    }

    /// SC-0wi8: a recovery-walk command (GoFinished / GoIdle / TERMINATE) arrived while a piece is
    /// LIVE and its definition has already been binned — this is SC-oi60's un-park walk running
    /// against an actively-rowing erg. Per the in-repo hardware truths this is what kills the
    /// piece and leaves the wedge screen streaming.
    private func wedgeOnWalkIntoLivePiece(_ opcode: String) {
        guard !wedged else { return }
        wedged = true
        wedgedAtDistance = distance
        logTransition("\(opcode) drove the un-park walk into a LIVE piece → erg WEDGED (SC-0wi8): distance frozen at \(String(format: "%.0f", distance))m, clock still ticking, FTMS pace forced out of range, further escapes are no-ops")
    }

    private func handleTerminate() {
        // SC-0wi8: TERMINATE on a wedged erg is a PROVEN no-op (the 2026-08-04 tethered capture
        // on SC-o1ur). Flash only — the phase does not move, so the app's recovery walk cannot
        // talk its way out of the wedge, which is the whole point of the scenario.
        if wedged {
            terminateFlashPending = true
            print("🧪 VPM5 🧱 TERMINATE ignored — erg is WEDGED (SC-0wi8); flash only, phase unchanged")
            return
        }
        // SC-o1ur (`-VirtualPM5DirtyOdometer`): TERMINATE against the lingering un-terminated
        // Just Row is ACKed at the control layer and IGNORED by the rowing engine — the
        // 2026-08-04 tether truth (TERMINATE at workoutRow: next 0x0031 byte-identical but for
        // elapsed; the erg then dropped to the "press Menu/Back to recover" screen). A fix that
        // fires only a bare TERMINATE therefore CANNOT pass against this knob. The modeled
        // escape is GoFinished-first (route()): end the piece, THEN terminate.
        if dirtyLinger {
            terminateFlashPending = true
            print("🧪 VPM5 🧱 TERMINATE ignored — lingering un-terminated Just Row holds the workoutRow lock (SC-o1ur 2026-08-04 model); flash only, phase unchanged")
            return
        }
        // SC-lnp1 (`-VirtualPM5IgnoreTerminateAtWorkoutRow`): a bare TERMINATE fired while the
        // piece is LIVE is ACKed at the control layer and IGNORED by the rowing engine — the
        // 2026-08-04 tether truth (next 0x0031 byte-identical but for elapsed;
        // wedge-implicated), now generalized beyond the DirtyOdometer boot linger to ANY live
        // piece (e.g. SC-lnp1's residual Just Row at the interval buzzer). A completion-time
        // park that fires only a bare TERMINATE CANNOT pass against this knob. The modeled
        // escape is the ERG DAY 2026-08-14 cadence: GoIdle (honored, parks the piece — see
        // route() 0x82) then TERMINATE, which arrives here at the parked `.logged` phase and
        // zeroes normally.
        if config.ignoreTerminateAtWorkoutRow, case .rowing = phase {
            terminateFlashPending = true
            print("🧪 VPM5 🧱 TERMINATE ignored — piece is LIVE at workoutRow (-VirtualPM5IgnoreTerminateAtWorkoutRow; 2026-08-04 tether truth); flash only, phase unchanged")
            return
        }
        // SC-0wi8: TERMINATE on an erg that is ACTIVELY ROWING is a no-op on real firmware — a
        // workoutRow erg never reports waitToBegin and does not stop because the app asked. The
        // default model above deliberately treats this UNCAPTURED corner as a real termination to
        // avoid stranding `.rowing` forever; that choice is what makes this bug unreachable in
        // sim, because the app TERMINATEs before every program and the emulator therefore always
        // has an idle erg to program. Under this flag we model the hardware truth instead, so the
        // app's own program can land on a still-live piece — which is the trigger. The resulting
        // "stall" is not a modelling accident here; it is the scenario.
        if config.offlineACKWhileRowing, case .rowing = phase {
            terminateFlashPending = true
            // TERMINATE alone does NOT wedge, even after a binned definition: the captures show a
            // live-piece TERMINATE is a flash-only no-op, and the app sends one routinely before
            // EVERY program. Wedging here would punish normal choreography and — worse — would
            // make a correct fix look ineffective, since that routine TERMINATE still gets sent.
            // The wedge belongs to the walk's destructive steps (GoIdle's User-ID yank and the
            // install-then-erase reprogram), handled in route().
            print("🧪 VPM5 🧱 TERMINATE ignored — piece is LIVE and the athlete is still pulling (SC-0wi8 model); flash only, phase unchanged")
            return
        }
        switch phase {
        case .logged, .ended:
            // Captured: terminate-from-logged zeroes everything after a short stale window.
            lastValues = (frozenElapsed, frozenDistance, workoutTypeByte)
            teardownWalkActive = config.eraseProgramOnTeardown
            if case .logged = phase { loggedParkEchoPending = config.terminateEchoesLoggedPark }   // SemperClock-q9jho
            phase = .staleWindow(framesLeft: teardownWalkActive ? 5 : 2, then: .clearToIdle)
            slaveState = .ready
            logTransition(teardownWalkActive
                ? "TERMINATE from logged park → teardown walk, terminate → rearm → waitToBegin (SemperClock-knzv)"
                : "TERMINATE from logged park → stale window → cleared idle")
        case .rowing(let piece), .resting(let piece, _):
            // SC-7nqt.12: an UNBOUNDED native interval ends ONLY here — the real erg ran
            // zombie intervals past the programmed count until the athlete hit TERMINATE,
            // and that manual terminate DID emit a real 0x0039 (type 0x07) → the app's
            // counter-driven finalize + re-arm. Walk .ended→.logged like a natural piece
            // end so emitEndOfWorkoutSummary fires the interval 0x0039 (clean
            // rounds×workMeters, work-only elapsed) + its paired 0x003A.
            if config.intervalUnbounded, case .interval = piece {
                endPiece(piece, note: "TERMINATE on unbounded interval → interval 0x0039 (type 0x07) + 0x003A, \(String(format: "%.0f", intervalCumulativeMeters))m rowed / clean summary, \(String(format: "%.1f", intervalWorkElapsed))s work → workoutEnd (SC-7nqt.12)")
                break
            }
            // UNCAPTURED corner: TERMINATE during an actively-rowing single piece (or a
            // mid-interval rest in the default count-honoring mode) — modeled as a real
            // termination (live values go stale, then the cleared idle park; no 0x0039, the
            // piece never completed). The virtual athlete never stops pulling MID-PIECE, so a flash-only
            // no-op here would strand the phase in .rowing forever and the F1 99 program reject
            // above would turn the app's TERMINATE→program recovery grammar (fresh-piece gate
            // timeout, mid-row reset/restart) into a permanent stall — a shape real hardware
            // cannot reach (adversarial P2 finding).
            lastValues = (elapsed, distance, workoutTypeByte)
            phase = .staleWindow(framesLeft: 2, then: .clearToIdle)
            slaveState = .ready
            logTransition("TERMINATE mid-row → stale window → cleared idle (UNCAPTURED corner, modeled as real termination — no 0x0039)")
            athleteStepsOff(after: "a TERMINATE mid-row")   // SemperClock-n8e4
        default:
            // Captured: terminate with nothing parked leaves counters UNCHANGED and
            // flashes a single 0x0B frame.
            terminateFlashPending = true
            slaveState = .ready
            logTransition("TERMINATE with nothing parked → 0x0B flash, counters unchanged")
        }
    }

    private func acceptProgram(_ piece: Piece) {
        // Captured: 1-3 in-flight frames still carry the previous piece's values.
        lastValues = (elapsed > 0 ? elapsed : frozenElapsed,
                      distance > 0 ? distance : frozenDistance,
                      workoutTypeByte)
        phase = .staleWindow(framesLeft: 2, then: .arm(piece))
        if config.firstFrameDelaySeconds > 0 {
            telemetryHeldUntilTick = totalTicks + Int((config.firstFrameDelaySeconds / 0.5).rounded(.up))
            print("🧪 VPM5 ⏳ program accepted — telemetry HELD \(String(format: "%.1f", config.firstFrameDelaySeconds))s (no 0x0031/32/33/35/FTMS notify) before the new piece's first frame (SemperClock-3ylom rig, FirstFrameDelay)")
        }
        switch piece {
        case .distance(let m):
            logTransition("distance program accepted: \(m)m → stale window → armed zeros")
        case .time(let s):
            logTransition("time program accepted: \(s)s → stale window → armed (counters RETAINED — LOG15)")
        case .calories(let c):
            logTransition("calorie program accepted: \(c) cal → stale window → armed zeros")
        case .interval(let m, let rest, let rounds):
            logTransition("interval program accepted: \(rounds)×\(m)m / \(rest)s → stale window → armed zeros")
        case .justRow:
            break
        }
    }

    private func acceptJustRow() {
        // Captured: Just Row resets counters at ENTRY (no stale window in LOG15).
        teardownWalkActive = false   // SemperClock-0vv1w: it arms from here and never reaches .clearToIdle
        resetPieceCounters()
        workoutTypeByte = 0x01
        durationBytes = (0, 0x80)
        phase = .armed(.justRow)
        armedTicks = 0
        logTransition("Just Row armed (counters reset at entry, no target, no summary)")
        logSettleOracle()
    }

    // MARK: - CSAFE responses

    private func respond(reject: Bool, echo: [UInt8]) {
        // Toggle rule (captured, 30/30): accepted responses flip the latch and use the
        // new value; rejects repeat the current value. Consecutive identical rejects
        // are then byte-identical and the app's duplicate dropper swallows them —
        // exactly like hardware.
        if !reject { toggleBit.toggle() }
        let status: UInt8 = (toggleBit ? 0x80 : 0x00)
            | (reject ? 0x10 : 0x00)
            | (slaveState.rawValue & 0x0F)
        lastACKSlaveState = CSAFESlaveState(rawValue: status & 0x0F)
        let frame = CSAFEFrameCodec.buildFrame(contents: [status] + echo)
        let deliver = { [weak self] in
            guard let self, self.isChannelOpen else { return }
            let hex = frame.map { String(format: "%02X", $0) }.joined(separator: " ")
            print("🧪 VPM5 📤 response: \(hex)")
            self.emit(Self.csafeRxUUID, Data(frame))
        }
        if config.responseLatencySeconds <= 0 {
            deliver()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + config.responseLatencySeconds, execute: deliver)
        }
    }

    // MARK: - Tick engine (0.5s, phase-independent — the stream NEVER stops)

    func tick() {
        totalTicks += 1
        logHRGapTransition()
        // SC-2rqd (`-VirtualPM5RowDuringRest`): athlete-continuity clock — runs BEFORE
        // advancePhase so an arm landing this tick sees the already-stroking athlete and
        // flywheel-starts immediately. Reset only by an actually-running piece; every parked/
        // walk phase between pieces counts toward (and then past) the glide-down quiet gap.
        if config.rowDuringRest {
            if case .rowing = phase {
                restStrokeQuietTicks = 0
            } else {
                restStrokeQuietTicks += 1
                if isRestStroking, totalTicks % 10 == 0 {
                    print("🧪 VPM5 🚣 rest-stroking with NO running piece (SC-2rqd): SR=\(config.strokeRate) live on 0x0032, 0x0031 counters parked at d=\(String(format: "%.1f", distance))m/frozen=\(String(format: "%.1f", frozenDistance))m")
                }
            }
        }
        advancePhase()
        applyHRRecoveryIfPiecelessAndEnabled()   // SC-3wbx
        if let u = telemetryHeldUntilTick, totalTicks >= u {   // SemperClock-3ylom rig: the hold ends; this tick sends
            telemetryHeldUntilTick = nil
            print("🧪 VPM5 ⏳ telemetry hold RELEASED — first frame of the new piece goes out now (SemperClock-3ylom rig)")
        }
        emitGeneralStatus()
        emitAdditionalStatus1()
        emitAdditionalStatus2()   // SC-fadm: 0x0033 live additional status 2
        if totalTicks % 2 == 0 {
            emitFTMSPair()
        }
        servicePendingSummary()
        serviceCooldown()
    }

    /// P2a: count down the held 0x0039s AFTER the tick's status frames, so the
    /// logged park keeps flowing through the gap and the summary lands late —
    /// even if a TERMINATE cleared the counters in the meantime (the bytes were
    /// pre-rendered at end-walk time, like the erg's log memory). FIFO: only the
    /// head counts down, at most one summary delivers per tick, and later pieces
    /// wait their turn behind it.
    private func servicePendingSummary() {
        guard !pendingSummaries.isEmpty else { return }
        pendingSummaries[0].ticksLeft -= 1
        if pendingSummaries[0].ticksLeft <= 0 {
            let head = pendingSummaries.removeFirst()
            deliverSummary(head.data, additional: head.additional, official: head.official)
        }
    }

    /// P2c: the athlete keys the manual piece only after the erg has been
    /// CONTINUOUSLY parked (.logged/.idle) for the full walk-over — the countdown
    /// only runs while parked and RESTARTS on any phase change out of the parked
    /// states, so a one-tick inter-round park can never race the app's
    /// next-round program (the knob models a SINGLE-piece session's cooldown).
    private func serviceCooldown() {
        guard let ticks = cooldownTicksUntilKeyed else { return }
        switch phase {
        case .idle, .logged:
            if ticks > 1 {
                cooldownTicksUntilKeyed = ticks - 1
                return
            }
            cooldownTicksUntilKeyed = nil
            cooldownFired = true
            // Keypad programming is not a CSAFE exchange: no response frame, the
            // slave state goes manual, and the piece walks the normal lifecycle
            // to a second legitimate 0x0039.
            slaveState = .manual
            print("🧪 VPM5 🧊 athlete keys a manual \(config.cooldownPieceMeters)m cooldown (keypad — no CSAFE)")
            acceptProgram(.distance(meters: config.cooldownPieceMeters))
        default:
            // Not parked: the walk-over restarts from the top.
            if ticks != cooldownWalkOverTicks {
                cooldownTicksUntilKeyed = cooldownWalkOverTicks
                print("🧪 VPM5 🧊 cooldown walk-over reset (erg left the parked state mid-walk)")
            }
        }
    }

    private func advancePhase() {
        switch phase {
        case .idle, .logged:
            break

        case .staleWindow(let framesLeft, let then):
            if framesLeft <= 1 {
                switch then {
                case .arm(let piece):
                    switch piece {
                    case .distance(let m):
                        resetPieceCounters()
                        workoutTypeByte = 0x03
                        durationBytes = (m, 0x80)
                    case .time(let s):
                        // Captured (LOG15 + Concept2Manager .singleTime gate-skip,
                        // SC-wmoo.1 c2): a TIME program NEVER resets the counters —
                        // the armed zeros in the raw log belong to the preceding
                        // terminate-from-logged, not the program. After that common
                        // flow the retained counters are already zero (bit-identical
                        // to LOG15); over leftover meters they persist through the
                        // whole piece — the SC-wmoo.1 shape, an uncaptured corner.
                        if elapsed > 0 || distance > 0 {
                            print("🧪 VPM5 ⚠️ UNCAPTURED: TIME piece armed over nonzero counters (el=\(String(format: "%.1f", elapsed)) d=\(String(format: "%.1f", distance))) — piece-internal 0x0039 values are a modeling choice")
                        }
                        workoutTypeByte = 0x05
                        durationBytes = (s * 100, 0x00)   // 0.01s units on the wire (LOG15: 50 46 00 / 0x00)
                    case .calories(let c):
                        resetPieceCounters()
                        workoutTypeByte = 0x0A
                        durationBytes = (c, 0x40)         // raw cals, unscaled (LOG11: 08 00 00 / 0x40)
                    case .interval(let m, let rest, let rounds):
                        // Resets like distance; workoutDuration carries the PER-INTERVAL work
                        // meters (log16 armed frame: FA 00 00 = 250 / durationType 0x80).
                        resetPieceCounters()
                        workoutTypeByte = 0x07
                        durationBytes = (m, 0x80)
                        intervalRestSeconds = rest
                        intervalRoundsRemaining = rounds
                        if config.intervalUnbounded {
                            print("🧪 VPM5 🔁 native interval armed: \(rounds)×\(m)m / \(rest)s rest — UNBOUNDED (SC-7nqt.12): ignores 0x18 count, arms zombie intervals past \(rounds), ends ONLY on TERMINATE (emits interval 0x0039 type 0x07 + 0x003A). Summary = clean \(rounds * m)m, work-only elapsed (SC-fadm)")
                        } else {
                            print("🧪 VPM5 🔁 native interval armed: \(rounds)×\(m)m / \(rest)s rest — count-honoring self-terminate (real erg ignores 0x18 + runs unbounded; -VirtualPM5IntervalUnbounded models that). 0x07 type + 0x05→0x09→0x03 walk CONFIRMED (SC-7nqt.5 capture); 0x09 frame body still modeled")
                        }
                    case .justRow:
                        resetPieceCounters()
                        workoutTypeByte = 0x01
                        durationBytes = (0, 0x80)
                    }
                    // SC-qv39 (`-VirtualPM5SpindownResidual`): the install is accepted ONTO the
                    // residual flywheel motion — the counter PRE-LOADS at the residual instead of
                    // the armed zeros, and NO reset ever follows: the 0x0031 stream climbs FROM
                    // the residual and the erg's own WORKOUTEND fires at counter=target (the
                    // ERG DAY 2026-08-14 d=19.8 shape). Scope = resetting natives only, exactly
                    // the app re-baseline's scope (TIME retains counters by its own rule; Just
                    // Row arms via acceptJustRow and is never gate-audited). One-shot.
                    if spindownResidualPending {
                        switch piece {
                        case .distance, .calories, .interval:
                            spindownResidualPending = false
                            spindownResidualConsumed = true
                            // SC-6qh6: the residual models a DIFFERENT arm-time truth on the same
                            // wire field (install accepted ONTO residual motion, counter then
                            // climbing from it). It owns this arm; the parked hold must not mask it.
                            parkedOdometerHold = nil
                            distance = Double(config.spindownResidualMeters)
                            elapsed = distance / 500.0 * config.paceSecondsPer500
                            print("🧪 VPM5 🌀 SPINDOWN-RESIDUAL: program (type 0x\(String(format: "%02X", workoutTypeByte)), duration \(durationBytes.value)) accepted ONTO the residual — counter PRE-LOADED at \(String(format: "%.1f", distance))m, NO reset will ever follow; 0x0031 climbs from the residual and the erg's own WORKOUTEND fires at counter=target (SC-qv39 ERG DAY 2026-08-14 d=19.8 shape; one-shot consumed, next arm CLEAN)")
                        case .time, .justRow:
                            break
                        }
                    }
                    // SC-6qh6: the parked-odometer hold covers RESETTING NATIVES only — the
                    // gate-audited set. A TIME piece runs over retained counters by its own rule
                    // and Just Row arms cumulatively; neither is ever gate-audited, so holding a
                    // stale distance there would model nothing and would corrupt the wire.
                    switch piece {
                    case .time, .justRow: parkedOdometerHold = nil
                    case .distance, .calories, .interval: break
                    }
                    armedTicks = 0
                    phase = .armed(piece)
                    logSettleOracle()
                    if let hold = parkedOdometerHold {
                        logTransition("armed (type 0x\(String(format: "%02X", workoutTypeByte)), duration \(durationBytes.value)) — PARKED ODOMETER: wire distance holds at \(String(format: "%.1f", hold))m until the first stroke (SC-6qh6 device truth), NOT the armed zeros")
                    } else {
                        logTransition("armed (type 0x\(String(format: "%02X", workoutTypeByte)), duration \(durationBytes.value))")
                    }
                case .clearToIdle:
                    teardownWalkActive = false
                    // SemperClock-gx4fl: the app TERMINATEs between two rows, and that clears the counters before the program
                    // that is to be ignored arrives. The clear before THAT program is lost too, or nothing would be left to see.
                    if config.ignoredProgramNumber > 1, programsReceived + 1 == config.ignoredProgramNumber {
                        print("🧪 VPM5 🪤 clear before program number \(config.ignoredProgramNumber) LOST: counters stay at \(Int(energyKcal)) cal, \(Int(distance)) m (SemperClock-gx4fl rig)")
                    } else {
                        resetPieceCounters()
                    }
                    workoutTypeByte = 0x01
                    durationBytes = (0, 0x80)
                    phase = .idle
                    logTransition("cleared to idle (zeros, type 0x01)")
                    // SC-qv39 (`-VirtualPM5SpindownResidual`): the still-spinning flywheel
                    // writes meters onto the just-zeroed counter — how the device's counter
                    // read 19.8 at install despite the walk's zeros. Keeps the idle/stale wire
                    // continuous with the armed pre-load; frames stay capture-shaped.
                    if spindownResidualPending {
                        distance = Double(config.spindownResidualMeters)
                        elapsed = distance / 500.0 * config.paceSecondsPer500
                        print("🧪 VPM5 🌀 SPINDOWN-RESIDUAL: terminate zeros RE-ACCRUED to \(String(format: "%.1f", distance))m by the still-spinning flywheel (idle counter carries the residual; SC-qv39 ERG DAY 2026-08-14)")
                    }
                }
            } else {
                phase = .staleWindow(framesLeft: framesLeft - 1, then: then)
            }

        case .armed(let piece):
            armedTicks += 1
            // SemperClock-q9jho (`lose@s`): the armed piece is silently gone before the first stroke.
            let armedPieceIsJustRow: Bool = { if case .justRow = piece { return true } else { return false } }()
            let loseAfter: Double? = config.script.lazy.compactMap { event -> Double? in
                if case .lose(let t) = event { return t } else { return nil }
            }.first
            if !scriptLoseFired, !armedPieceIsJustRow, let loseAfter, Double(armedTicks) * 0.5 >= loseAfter {
                scriptLoseFired = true
                print("🧪 VPM5 🎬 script: the armed \(piece) piece is LOST after \(String(format: "%.1f", Double(armedTicks) * 0.5))s unstarted — the erg falls back to a plain Just Row, no ACK, no 0x0039 (SemperClock-q9jho)")
                acceptJustRow()
                break
            }
            // SC-2rqd: an athlete stroking through the rest window is already on the flywheel
            // when the program lands — no startDelay wind-up. This is what banks 0x0031 meters
            // into the armed piece during the remaining rest (the SC-qq4w shape).
            let athleteAlreadyPulling = isRestStroking
            // SemperClock-n8e4: a stepped-off athlete is not on the erg yet, however long the piece has been armed.
            let athleteOnErg = (stepOffUntilTick.map { totalTicks >= $0 } ?? true) && !Self.athleteSitsOutAppRest   // iga0j
            if !athleteOnErg, Double(armedTicks) * 0.5 >= config.startDelay, !stepOffWaitAnnounced, let until = stepOffUntilTick {
                stepOffWaitAnnounced = true
                print("🧪 VPM5 🚶 piece ARMED, athlete still OFF the erg — back in \(String(format: "%.1f", Double(until - totalTicks) * 0.5))s (SemperClock-n8e4)")
            }
            // SemperClock-3ylom rig (FirstFrameDelay): an erg still re-arming has not shown the new piece yet, so no
            // stroke can start it — else its first frame after the hold carries metres (ARM-ODOMETER DIRTY, rig 0755).
            if ((Double(armedTicks) * 0.5 >= config.startDelay && athleteOnErg) || athleteAlreadyPulling) && !telemetryHeld {
                let heldBySteppingOff = stepOffUntilTick != nil
                stepOffUntilTick = nil
                rowingTicks = 0
                dragFactor = 0
                // SemperClock-mwqp2: a frozen strap keeps REPEATING its last value across an
                // interval boundary — the erg has nothing new to report, so it reports the old
                // thing. Resetting to hrStart here is what silently thawed the first cut of this
                // knob (110 bpm engaged, 95 bpm on release).
                if !hrHoldActive { currentHR = Double(config.hrStart) }
                // TIME pieces run over RETAINED counters — completion and the
                // 0x0039 measure from this baseline. Everything else starts at 0.
                if case .time = piece {
                    pieceStartElapsed = elapsed
                    pieceStartDistance = distance
                } else {
                    pieceStartElapsed = 0
                    pieceStartDistance = 0
                }
                phase = .rowing(piece)
                // SC-6qh6: the stroke that starts the flywheel is exactly what moves a real PM5's
                // counter off the previous piece — release the hold here and the new piece's zeros
                // finally reach the wire, which is what lets a consumer's fresh-piece gate release
                // CLEAN instead of timing out.
                if let hold = parkedOdometerHold {
                    parkedOdometerHold = nil
                    print("🧪 VPM5 🅿️ PARKED-ODOMETER released (SC-6qh6): first stroke — wire distance drops \(String(format: "%.1f", hold))m → 0.0m, the new piece's counter is finally visible")
                }
                if athleteAlreadyPulling, Double(armedTicks) * 0.5 < config.startDelay {
                    logTransition("flywheel start IMMEDIATE — athlete was already stroking through rest (-VirtualPM5RowDuringRest, SC-2rqd); 0x0031 meters now bank during the remaining rest window")
                } else if heldBySteppingOff {
                    logTransition("flywheel start (athlete pulls — back on the erg after stepping off \(String(format: "%.1f", config.stepOffSeconds))s, SemperClock-n8e4)")
                } else {
                    logTransition("flywheel start (athlete pulls)")
                }
            }

        case .rowing(let piece):
            rowingTicks += 1
            elapsed += 0.5
            intervalTotalElapsed += 0.5   // SC-7nqt.11: whole-session clock (wire `elapsed` is per-interval)
            intervalWorkElapsed += 0.5    // SC-fadm: WORK-only (NOT incremented in `.resting`)
            applyScript()
            guard case .rowing = phase else { break }   // SemperClock-2hpb, -b7987: a script event just ended this tick's piece
            // SC-0wi8: a WEDGED erg keeps streaming and keeps its piece clock running, but the
            // rowing engine is gone: distance stops accruing and no valid pace is produced. The
            // athlete is still pulling — this is the erg's failure, not the athlete stopping,
            // which is why `elapsed` above is deliberately NOT frozen with it.
            if wedged {
                distance = wedgedAtDistance
                break
            }
            // SemperClock-iga0j: the athlete sat down at the app's "Time!": the piece clock runs, the flywheel does not.
            if Self.athleteSitsOutAppRest { break }
            if !scriptStopped {
                // Bounded jitter keeps every value inside the app's plausibility filters.
                // SC-mib2: the finishing kick swaps the base pace for the rest of the piece.
                let basePace: Double = {
                    guard config.finishKickPace > 0, elapsed >= config.finishKickAfterSeconds else {
                        return config.paceSecondsPer500
                    }
                    if !finishKickAnnounced {
                        finishKickAnnounced = true
                        logTransition("🧪 SC-mib2 finishing kick: \(config.paceSecondsPer500)s → \(config.finishKickPace)s/500m at \(String(format: "%.1f", elapsed))s")
                    }
                    return config.finishKickPace
                }()
                currentPace = basePace + Double(Int.random(in: -2...2, using: &rng))
                let distanceDelta = (500.0 / currentPace) * 0.5
                distance += distanceDelta
                intervalCumulativeMeters += distanceDelta  // SC-7nqt.11: monotonic totalWorkDistance
                avgPaceAccumulator += currentPace
                paceSamples += 1
                strokePhaseTicks += 1
                let ticksPerStroke = max(2, Int((60.0 / Double(config.strokeRate)) / 0.5))
                if strokePhaseTicks >= ticksPerStroke {
                    strokePhaseTicks = 0
                    strokeCount += 1
                    emitStrokeData()   // SC-us0r: 0x0035 is per-STROKE, not periodic (captured)
                }
                if rowingTicks > 2 { dragFactor = 122 + Int(rng.next() % 3) }
                // HR ramp ~0.55 bpm/s toward peak with ±1 jitter
                if config.strapPresent {
                    // SemperClock-mwqp2: during the hold window currentHR is left EXACTLY as it
                    // was — not zeroed, not sentinelled. Every subsequent 0x0032[6] / FTMS[16] /
                    // 0x0039[11] therefore repeats the same byte at the normal cadence, which is
                    // what the real erg does when a strap drops. Nothing about the stream's
                    // timing changes, so silence-based and age-based detectors see nothing.
                    if hrHoldActive {
                        if !hrHoldLogged {
                            hrHoldLogged = true
                            logTransition("SemperClock-mwqp2 HR HOLD engaged: \(Int(currentHR)) bpm frozen for \(Int(config.hrHoldSeconds))s at unchanged cadence — the strap dropped but the erg keeps REPEATING the last value (device truth 2026-08-27)")
                        }
                    } else {
                        if hrHoldLogged, !hrHoldReleaseLogged {
                            hrHoldReleaseLogged = true
                            logTransition("SemperClock-mwqp2 HR HOLD released after \(Int(config.hrHoldSeconds))s — ramp resumes from \(Int(currentHR)) bpm")
                        }
                        currentHR = min(Double(config.hrPeak), currentHR + 0.275) + Double(Int.random(in: -1...1, using: &rng))
                    }
                }
                let energyDelta = (wattsNow() * 3.44 + 300.0) / 3600.0 * 0.5
                energyKcal += energyDelta
                // SC-fadm: whole-piece accumulators for the 0x003A/0x0033 cal + avg-watt
                // fields (energyKcal resets each interval work round, these do not).
                pieceEnergyTotal += energyDelta
                pieceWattSum += wattsNow()
                pieceWattSamples += 1
            }
            switch piece {
            case .distance(let m):
                if distance >= Double(m) {
                    // Captured: distance pieces freeze EXACTLY at target.
                    distance = Double(m)
                    endPiece(piece, note: "target reached: \(m)m in \(String(format: "%.1f", elapsed))s → workoutEnd")
                }
            case .time(let s):
                if elapsed - pieceStartElapsed >= Double(s) {
                    // Captured (LOG15): elapsed freezes EXACTLY at target (18000
                    // exact); distance freezes wherever it was. 0.5s ticks over
                    // integer seconds always land exactly on the boundary.
                    elapsed = pieceStartElapsed + Double(s)
                    endPiece(piece, note: "target reached: \(s)s (\(String(format: "%.1f", distance - pieceStartDistance))m rowed) → workoutEnd")
                }
            case .calories(let c):
                if energyKcal >= Double(c) - 0.30 {
                    // Freeze energy just UNDER the target so the final FTMS-B
                    // total floors to target-1 — the SC-zjrh wire artifact the
                    // app's `>= target-1 || pm5SaysDone` guard exists for. The
                    // extra clamp keeps the floor deterministic at any pace.
                    energyKcal = min(energyKcal, Double(c) - 0.01)
                    endPiece(piece, note: "target reached: \(c) cal (frozen at \(String(format: "%.2f", energyKcal)) kcal → wire floor \(Int(energyKcal))) → workoutEnd")
                }
            case .interval(let m, _, _):
                if distance >= Double(m) {
                    // Captured (log16): the athlete paddles ~2-3m past target into the
                    // work→rest transition (d 250.0→253.2) — keep the NATURAL overshoot
                    // (unlike distance singles, which snap to exactly target).
                    intervalRoundsRemaining -= 1
                    if !config.intervalUnbounded && intervalRoundsRemaining <= 0 {
                        // Final interval (count-honoring DEFAULT): NO rest — walk straight to
                        // workoutEnd + one 0x0039. Elapsed reported is WORK-only (SC-fadm).
                        endPiece(piece, note: "final interval done: \(String(format: "%.0f", intervalCumulativeMeters))m total in \(String(format: "%.1f", intervalWorkElapsed))s work → workoutEnd")
                    } else {
                        // Enter rest (state 0x09→0x03). Per-interval elapsed + distance FREEZE
                        // at the overshoot here and reset to 0 at the next work start (log16).
                        // Rest duration comes from the wire (0x04), == the app's config.restDuration,
                        // so the emulator and the app's own rest timer stay round-by-round synced.
                        // SC-7nqt.12: under -VirtualPM5IntervalUnbounded the real erg IGNORES the
                        // 0x18 count and keeps arming zombie intervals PAST it (intervalRoundsRemaining
                        // goes ≤0/negative — tracked, never a terminator); the piece ends ONLY on a
                        // manual TERMINATE, which then emits the interval 0x0039+0x003A (handleTerminate).
                        intervalRestFramesTotal = max(2, Int((Double(intervalRestSeconds) / 0.5).rounded()))
                        if config.rowDuringRest { hasEndedAPieceThisSession = true }  // SC-2rqd: native-interval rest counts as between-pieces
                        phase = .resting(piece, framesLeft: intervalRestFramesTotal)
                        let leftNote = config.intervalUnbounded && intervalRoundsRemaining <= 0
                            ? "UNBOUNDED +\(1 - intervalRoundsRemaining) past count"
                            : "\(intervalRoundsRemaining) left"
                        logTransition("interval work done (\(leftNote), \(String(format: "%.1f", distance))m / \(String(format: "%.0f", intervalCumulativeMeters))m cum) → rest \(intervalRestSeconds)s")
                    }
                }
            case .justRow:
                break
            }

        case .ended(let piece, let framesLeft):
            if framesLeft <= 1 {
                emitEndOfWorkoutSummary(piece)
                phase = .logged(piece)
                logTransition("workoutLogged (parked, frozen broadcast continues)")
            } else {
                phase = .ended(piece, framesLeft: framesLeft - 1)
            }

        case .resting(let piece, let framesLeft):
            intervalTotalElapsed += 0.5   // the session clock runs through rest (wire `elapsed` frozen)
            if framesLeft <= 1 {
                // Rest over → next work round. Per-interval reset (log16): elapsed + distance
                // to 0, FTMS-B stroke/energy counters to 0; cumulative meters, session clock,
                // and rowingTicks (so the state stays 0x05, no 0x00 pre-flip) are RETAINED.
                // No startDelay for rounds 2+ — the athlete never left the erg → straight to rowing.
                elapsed = 0
                distance = 0
                strokeCount = 0
                strokePhaseTicks = 0
                lastStrokeDistance = 0   // SC-us0r
                energyKcal = 0
                phase = .rowing(piece)
                logTransition("interval rest over → next work round (per-interval elapsed+distance reset)")
            } else {
                phase = .resting(piece, framesLeft: framesLeft - 1)
            }
        }
    }

    /// Shared end-walk entry: freeze the wire values, mark the erg self-logged,
    /// and start the 3-4 frame workoutEnd window (identical for all piece types).
    private func endPiece(_ piece: Piece, note: String) {
        if !scriptEndFired, let t = config.script.lazy.compactMap({ (e: ScriptEvent) -> Double? in
            if case .end(let t) = e { return t } else { return nil } }).first {
            print("🧪 VPM5 ⚠️ script end@\(t) NOT FIRED: this piece ended first, at \(String(format: "%.1f", elapsed))s (SemperClock-b7987)")
        }
        frozenElapsed = elapsed
        frozenDistance = distance
        slaveState = .manual  // by the time the app's GoFinished arrives, the erg self-logged
        if config.rowDuringRest { hasEndedAPieceThisSession = true }  // SC-2rqd: rest-stroking exists only BETWEEN pieces
        athleteStepsOff(after: "the piece's end")   // SemperClock-n8e4
        // SC-6qh6 (`-VirtualPM5ParkedOdometerUntilStroke`): the head unit keeps showing THIS
        // piece's metres while the next one sits armed at waitToBegin — only a stroke moves the
        // counter (DEVICE 2026-08-16: 26 identical d=500.0 frames across an ~18s armed window).
        if config.parkedOdometerUntilStroke {
            parkedOdometerHold = distance
            print("🧪 VPM5 🅿️ PARKED-ODOMETER hold armed (SC-6qh6): the next armed (waitToBegin) window will report d=\(String(format: "%.1f", distance))m — this piece's odometer — until the first stroke moves it")
        }
        // SC-qv39 (`-VirtualPM5SpindownResidual`): the flywheel outlives the piece — arm the
        // residual for the next resetting-native install (one-shot; see the Config doc).
        if config.spindownResidual, !spindownResidualConsumed, !spindownResidualPending {
            spindownResidualPending = true
            print("🧪 VPM5 🌀 SPINDOWN-RESIDUAL armed (SC-qv39): flywheel keeps ~\(config.spindownResidualMeters)m of residual motion past this piece end — teardown zeros will re-accrue it and the NEXT resetting-native install will be accepted ONTO it (counter pre-load, NO reset follows; one-shot)")
        }
        phase = .ended(piece, framesLeft: 3 + Int(rng.next() % 2))
        logTransition(note)
        if config.cooldownImmediateMeters > 0, !cooldownImmediateFired, case .distance = piece {
            cooldownImmediateFired = true
            let endedAt = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + config.cooldownImmediateGapSeconds) { [weak self] in
                guard let self else { return }
                self.resetPieceCounters()
                self.workoutTypeByte = 0x01
                self.durationBytes = (0, 0x80)
                self.distance = Double(self.config.cooldownImmediateMeters)
                self.elapsed = self.distance / 500.0 * self.config.paceSecondsPer500
                self.rowingTicks = 3
                self.phase = .rowing(.justRow)
                self.emitGeneralStatus()
                let ms = Int(Date().timeIntervalSince(endedAt) * 1000)
                print("🧪 VPM5 🧊 COOLDOWN-IMMEDIATE frame SENT: new Just Row 0x0031 d=\(self.config.cooldownImmediateMeters)m elapsed=\(String(format: "%.2f", self.elapsed))s (a fresh piece: below the finished piece's clock), \(ms) ms after the piece end at \(String(format: "%.3f", endedAt.timeIntervalSince1970)) (SemperClock-ypaqi)")
            }
        }
    }

    private func applyScript() {
        for event in config.script {
            switch event {
            case .stop(let t) where !scriptStopped && elapsed >= t:
                scriptStopped = true
                print("🧪 VPM5 🎬 script: athlete STOPPED at \(String(format: "%.1f", elapsed))s (distance stalls, clock runs)")
            case .resume(let t) where scriptStopped && elapsed >= t:
                scriptStopped = false
                print("🧪 VPM5 🎬 script: athlete RESUMED at \(String(format: "%.1f", elapsed))s")
            case .menu(let t) where !scriptMenuFired && elapsed >= t:
                scriptMenuFired = true
                // Keypad, as in serviceCooldown: not a CSAFE exchange, so no response frame. And no endPiece: the
                // walk to .logged is what writes a 0x0039, so skipping it is what makes this a Menu/Back.
                slaveState = .manual
                print("🧪 VPM5 🎬 script: athlete pressed Menu/Back at \(String(format: "%.1f", elapsed))s — piece gone, no 0x0039 (SemperClock-2hpb)")
                acceptJustRow()
            case .end(let t) where !scriptEndFired && elapsed >= t:
                scriptEndFired = true
                guard case .rowing(let piece) = phase else { break }
                switch piece {
                case .distance, .calories:
                    // endPiece, not the snap-to-target branch, so the summary carries the PARTIAL distance.
                    endPiece(piece, note: "script: the erg ended the piece EARLY at \(String(format: "%.1f", elapsed))s, \(String(format: "%.1f", distance))m (SemperClock-b7987)")
                default:
                    print("🧪 VPM5 ⚠️ script end@\(t) NOT FIRED: this piece is not a distance or calorie piece (SemperClock-b7987)")
                }
            case .disconnect(let t, let after) where !scriptDisconnectFired && elapsed >= t:
                scriptDisconnectFired = true
                print("🧪 VPM5 🔌 script: BLE DROP at \(String(format: "%.1f", elapsed))s — link down, auto-reconnect in \(String(format: "%.0f", after))s (firmware phase survives)")
                // Defer to the main queue: the manager's disconnect() invalidates this
                // very tick timer, so let the in-flight tick finish first.
                DispatchQueue.main.async { [weak self] in
                    self?.onDisconnectRequest?(after)
                }
            default:
                break
            }
        }
    }

    private func resetPieceCounters() {
        elapsed = 0
        distance = 0
        frozenElapsed = 0
        frozenDistance = 0
        rowingTicks = 0
        strokeCount = 0
        strokePhaseTicks = 0
        lastStrokeDistance = 0   // SC-us0r
        energyKcal = 0
        avgPaceAccumulator = 0
        paceSamples = 0
        dragFactor = 0
        scriptStopped = false
        intervalCumulativeMeters = 0   // SC-7nqt.11: reset at every arm (per-interval reset keeps it)
        intervalTotalElapsed = 0
        intervalWorkElapsed = 0         // SC-fadm
        pieceEnergyTotal = 0            // SC-fadm
        pieceWattSum = 0                // SC-fadm
        pieceWattSamples = 0            // SC-fadm
    }

    private func wattsNow() -> Double {
        // Concept2 relation: watts = 2.80 / (pace per meter)^3 — validated against the
        // captured pair 111 s/500m ↔ 254W.
        let pacePerMeter = currentPace / 500.0
        return 2.80 / (pacePerMeter * pacePerMeter * pacePerMeter)
    }

    // MARK: - Frame synthesis

    private func u16LE(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    private func u24LE(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF)] }

    /// Current on-wire (elapsed, distance, state byte, rowing/stroke states) per phase.
    private func wireValues() -> (elapsed: Double, distance: Double, state: UInt8, rowing: UInt8, stroke: UInt8, type: UInt8) {
        switch phase {
        case .idle:
            // Consume the terminate flash HERE (LOG11: the 0x0B frame emits where
            // the terminate happened) so it never displaces into the next piece's
            // first armed frame (off-catalog).
            if terminateFlashPending {
                terminateFlashPending = false
                return (elapsed, distance, 0x0B, 0, 1, workoutTypeByte)
            }
            return (elapsed, distance, 0x00, 0, 0, workoutTypeByte)
        case .staleWindow(let framesLeft, _):
            if loggedParkEchoPending {   // SemperClock-q9jho: the erg's pre-TERMINATE report is still on the wire
                loggedParkEchoPending = false
                logTransition("SemperClock-q9jho echo: first frame after TERMINATE still reads the logged park (0x0C, \(String(format: "%.1f", lastValues.distance))m, type 0x\(String(format: "%02X", lastValues.type)))")
                return (lastValues.elapsed, lastValues.distance, 0x0C, 0, 1, lastValues.type)
            }
            if teardownWalkActive {   // SemperClock-knzv: terminate, then rearm; waitToBegin only once it is over
                return (lastValues.elapsed, lastValues.distance, framesLeft > 2 ? 0x0B : 0x0D, 0, 1, lastValues.type)
            }
            if terminateFlashPending {
                terminateFlashPending = false
                return (lastValues.elapsed, lastValues.distance, 0x0B, 0, 1, lastValues.type)
            }
            return (lastValues.elapsed, lastValues.distance, 0x00, 0, 1, lastValues.type)
        case .armed:
            if terminateFlashPending {
                terminateFlashPending = false
                return (elapsed, distance, 0x0B, 0, 1, workoutTypeByte)
            }
            // Post-reset counters: 0/0 for distance/cal/JustRow (bit-identical to
            // the P1 hard zeros); RETAINED live values for TIME (never reset —
            // zero anyway after the common terminate-from-logged flow, LOG15).
            // SC-6qh6 (`-VirtualPM5ParkedOdometerUntilStroke`): a real PM5 does NOT move its
            // counter when it accepts a piece — the first stroke does. While the hold is set the
            // DISTANCE field reports the previous piece's odometer, frozen, for the whole armed
            // window (device 2026-08-16: 26 identical d=500.0 frames). Wire-level only.
            return (elapsed, parkedOdometerHold ?? distance, 0x00, 0, 0, workoutTypeByte)
        case .rowing:
            if terminateFlashPending { terminateFlashPending = false }
            // Captured: elapsed ticks 1-2 frames BEFORE the state byte flips. Interval WORK
            // reads 0x05 intervalWorkDistance (log16); single pieces read 0x01 workoutRow.
            let workState: UInt8 = workoutTypeByte == 0x07 ? 0x05 : 0x01
            let state: UInt8 = rowingTicks <= 2 ? 0x00 : workState
            let stroke: UInt8 = scriptStopped ? 1 : (strokePhaseTicks % 2 == 0 ? 2 : 4)
            return (elapsed, distance, state, scriptStopped ? 0 : 1, stroke, workoutTypeByte)
        case .resting(_, let framesLeft):
            // SC-7nqt.11 / SC-fadm: the FIRST 1-2 rest frames read 0x09 intervalWorkDistanceToRest,
            // the remainder 0x03 intervalRest — the 0x05→0x09→0x03 SEQUENCE is CONFIRMED by the
            // 2026-07-20 capture; only the 0x09 frame BODY (elapsed/distance bytes) is still modeled.
            // elapsed + distance stay FROZEN at the work overshoot; rowingState 0 (paddling
            // stopped), strokeState settles to 1. Distance resets to 0 on the next work round.
            let state: UInt8 = framesLeft > intervalRestFramesTotal - 2 ? 0x09 : 0x03
            return (elapsed, distance, state, 0, 1, workoutTypeByte)
        case .ended:
            return (frozenElapsed, frozenDistance, 0x0A, 0, 1, workoutTypeByte)
        case .logged:
            // Captured: the park keeps the piece's workoutType until TERMINATE/exit.
            return (frozenElapsed, frozenDistance, 0x0C, 0, 1, workoutTypeByte)
        }
    }

    private func emitGeneralStatus() {
        guard !telemetryHeld else { return }   // SemperClock-3ylom rig: FirstFrameDelay hold
        let v = wireValues()
        var bytes: [UInt8] = []
        bytes += u24LE(Int(v.elapsed * 100))
        bytes += u24LE(Int(v.distance * 10))
        bytes.append(v.type)                       // workoutType
        bytes.append(intervalTypeByte(for: v.type, state: v.state)) // intervalType (piece/phase-specific, captured)
        bytes.append(v.state)                      // workoutState
        bytes.append(v.rowing)                     // rowingState
        bytes.append(v.stroke)                     // strokeState
        // totalWorkDistance: TIME/CAL singles broadcast 0 for the WHOLE piece
        // (LOG15/LOG11). Distance keeps Int(v.distance) — a P1 golden-locked
        // divergence from capture (real singles show 0 too); P3 recalibration.
        // Intervals (0x07) ride the MONOTONIC cumulative across rounds — incl. the
        // per-interval distance byte having reset (log16: 250→518→771).
        let totalWorkDistance: Int
        switch v.type {
        case 0x05, 0x0A: totalWorkDistance = 0
        case 0x07: totalWorkDistance = Int(intervalCumulativeMeters)
        default: totalWorkDistance = Int(v.distance)
        }
        bytes += u24LE(totalWorkDistance)
        bytes += u24LE(durationBytes.value)        // workoutDuration
        bytes.append(durationBytes.type)           // durationType (0x80 distance)
        bytes.append(UInt8(clamping: dragFactor))  // drag factor (0 until first strokes)
        emit(Self.generalStatusUUID, Data(bytes))
    }

    private func emitAdditionalStatus1() {
        guard !telemetryHeld else { return }   // SemperClock-3ylom rig: FirstFrameDelay hold
        let v = wireValues()
        let rowingLive = !scriptStopped && isRowingPhase
        let speed = rowingLive ? 500.0 / currentPace : 0
        var bytes: [UInt8] = []
        bytes += u24LE(Int(v.elapsed * 100))
        bytes += u16LE(Int(speed * 1000))                       // 0.001 m/s
        // SC-2rqd: the stroke-rate byte is INSTANTANEOUS flywheel cadence, so a rest-stroking
        // athlete shows here even with no running piece (speed/pace stay 0 — piece metrics).
        // This is the app's own documented assumption ("concept2StrokeRate streams off the
        // erg's live status regardless of program state") and the SC-eye8 detector's signal.
        bytes.append(UInt8(clamping: (isRowingPhase || isRestStroking) ? config.strokeRate : 0))
        bytes.append(strapByteFor0032())                        // HR or 0xFF
        bytes += u16LE(Int(currentPace * 100))                  // current pace 0.01 s/500m
        bytes += u16LE(Int(avgPace() * 100))                    // avg pace
        // SC-7nqt.11: during interval REST the erg counts the rest down in 0x0032[13:16]
        // (u24LE ×0.01s, 1.00s per 2 frames — log16). Cosmetic for the app (its parser stops
        // at byte 10) but faithful + log-visible; zero in every other phase (bit-identical to P1).
        let restCentis: Int = {
            if case .resting(_, let framesLeft) = phase { return max(0, Int(Double(framesLeft) * 0.5 * 100)) }
            return 0
        }()
        bytes += [0, 0]                                         // interval rest distance (bytes 11-12)
        bytes += u24LE(restCentis)                             // interval rest time (bytes 13-15)
        bytes.append(0)                                        // byte 16
        emit(Self.additionalStatus1UUID, Data(bytes))
    }

    /// SC-fadm: 0x0033 Additional Status 2 (live, ~2Hz, 20 bytes). The app reads only bytes
    /// 0-7 (elapsed, interval count, avg power, total calories); bytes 8-19 are populated with
    /// self-consistent split values (§3 layout) but the parser ignores them.
    private func emitAdditionalStatus2() {
        guard !telemetryHeld else { return }   // SemperClock-3ylom rig: FirstFrameDelay hold
        let v = wireValues()
        let avgW = pieceWattSamples > 0 ? Int((pieceWattSum / Double(pieceWattSamples)).rounded()) : 0
        let totalCal = Int(pieceEnergyTotal.rounded())
        // Completed interval count = programmed − remaining, from the live interval piece.
        let intervalsDone: Int = {
            switch phase {
            case .rowing(.interval(_, _, let rounds)), .resting(.interval(_, _, let rounds), _):
                return max(0, rounds - intervalRoundsRemaining)
            default: return 0
            }
        }()
        var b: [UInt8] = []
        b += u24LE(Int(v.elapsed * 100))                    // 0-2   elapsed ×0.01s
        b.append(UInt8(clamping: intervalsDone))            // 3     interval count
        b += u16LE(min(max(0, avgW), 0xFFFF))               // 4-5   avg power (app reads)
        b += u16LE(min(max(0, totalCal), 0xFFFF))           // 6-7   total calories (app reads)
        b += u16LE(min(max(0, Int(avgPace() * 100)), 0xFFFF)) // 8-9   split avg pace ×0.01s/500m
        b += u16LE(min(max(0, avgW), 0xFFFF))               // 10-11 split avg power
        b += u16LE(0)                                       // 12-13 split avg cal (modeled 0)
        b += u24LE(0)                                       // 14-16 last split time (modeled 0)
        b += u24LE(0)                                       // 17-19 last split dist (modeled 0)
        emit(Self.additionalStatus2UUID, Data(b))
    }

    /// SC-3wbx: decay HR toward the resting floor once the piece is over. See `Config`. The strap is
    /// still on the athlete's chest and the erg is still streaming — only the ROWING stopped.
    private func applyHRRecoveryIfPiecelessAndEnabled() {
        guard config.hrRecoveryRestingBPM > 0, config.strapPresent, currentHR > 0 else { return }
        switch phase {
        case .ended, .logged, .idle: break
        default: return   // rowing / armed / staleWindow / interval rest keep their existing model
        }
        let floor = Double(config.hrRecoveryRestingBPM)
        guard currentHR > floor + 0.1 else { return }
        // Exponential approach, evaluated per 0.5s tick.
        let alpha = 1 - exp(-0.5 / config.hrRecoveryTau)
        let before = currentHR
        currentHR += (floor - currentHR) * alpha
        if !hrRecoveryAnnounced {
            hrRecoveryAnnounced = true
            logTransition("🧪 SC-3wbx HR recovery engaged: \(Int(before)) bpm decaying toward \(Int(floor)) (tau \(Int(config.hrRecoveryTau))s) — the strap keeps reporting after the piece ends")
        }
    }

    /// 0x0035 Stroke Data — the characteristic that carries the app's ONLY stroke-count source
    /// (`Concept2Manager.parseStrokeData`, bytes 18-19). The emulator never emitted it, so
    /// `concept2StrokeCount` was nil in EVERY sim run and no fixture could see a stroke total —
    /// which is how SC-us0r's stroke half reached this session unverifiable. Added with SC-us0r.
    ///
    /// Layout is the LIVE-CAPTURED field map from the 2026-07-20 erg session
    /// (`.claude/pm5-emulator/erg-capture-2026-07-20-sc7nqt5.md`, sample
    /// `52 01 00 61 00 00 67 50 93 00 C6 02 27 04 C4 02 B0 06 02 00`), not the app's expectations:
    /// elapsed u24×0.01s · distance u24×0.1m · driveLength u8×0.01m · driveTime u8×0.01s ·
    /// recovery u16×0.01s · strokeDistance u16×0.01m · peak/avg drive force u16×0.1lbs ·
    /// workPerStroke u16×0.1J · strokeCount u16.
    ///
    /// MODELED, not captured (the capture gave one sample, not a physics model): drive length and
    /// drive time are held at the captured constants; the two forces are derived from work over
    /// drive length with a 1.5× peak/avg ratio. Only the count, elapsed, distance and per-stroke
    /// distance are load-bearing today — treat the force fields as shape, not truth, and re-derive
    /// them from a capture before any assertion depends on them.
    private func emitStrokeData() {
        guard !telemetryHeld else { return }   // SemperClock-3ylom rig: FirstFrameDelay hold
        let v = wireValues()
        let strokePeriod = 60.0 / Double(max(1, config.strokeRate))
        let strokeDistance = max(0, distance - lastStrokeDistance)
        // Captured first-stroke edge: work-per-stroke and recovery are 0 on stroke #1 (nothing
        // prior to integrate) and populate from stroke #2.
        let isFirstStroke = strokeCount <= 1
        let driveTime = 0.80                                   // captured constant
        let driveLength = 1.03                                 // captured constant
        let recovery = isFirstStroke ? 0 : max(0, strokePeriod - driveTime)
        let workPerStroke = isFirstStroke ? 0 : wattsNow() * strokePeriod          // J
        let avgForceNewtons = driveLength > 0 ? workPerStroke / driveLength : 0    // J/m = N
        let avgForceLbs = avgForceNewtons * 0.224809
        var b: [UInt8] = []
        b += u24LE(Int((v.elapsed * 100).rounded()))                       // 0-2   elapsed ×0.01s
        b += u24LE(Int((v.distance * 10).rounded()))                       // 3-5   distance ×0.1m
        b.append(UInt8(clamping: Int(driveLength * 100)))                  // 6     drive length
        b.append(UInt8(clamping: Int(driveTime * 100)))                    // 7     drive time
        b += u16LE(min(0xFFFF, Int((recovery * 100).rounded())))           // 8-9   recovery
        b += u16LE(min(0xFFFF, Int((strokeDistance * 100).rounded())))     // 10-11 stroke distance
        b += u16LE(min(0xFFFF, Int((avgForceLbs * 1.5 * 10).rounded())))   // 12-13 peak force (modeled)
        b += u16LE(min(0xFFFF, Int((avgForceLbs * 10).rounded())))         // 14-15 avg force (modeled)
        b += u16LE(min(0xFFFF, Int((workPerStroke * 10).rounded())))       // 16-17 work per stroke
        b += u16LE(min(0xFFFF, strokeCount))                               // 18-19 STROKE COUNT
        lastStrokeDistance = distance
        emit(Self.strokeDataUUID, Data(b))
    }

    private func emitFTMSPair() {
        guard !telemetryHeld else { return }   // SemperClock-3ylom rig: FirstFrameDelay hold
        let v = wireValues()
        let rowingLive = isRowingPhase && !scriptStopped && !wedged
        let watts = rowingLive ? Int(wattsNow()) : 0
        // SC-0wi8: a wedged erg reports no usable instantaneous pace. 0 is OUTSIDE the consumer's
        // 60 < paceRaw < 600 plausibility window (Concept2Manager.parseFitnessData), so the app
        // discards it and — because `currentPace` is only ever ASSIGNED inside that window and is
        // never cleared mid-piece — the rendered /500m holds its last good value forever. That
        // stale-hold is the SYMPTOM under test; do not "fix" it by emitting a valid slow pace.
        //
        // SC-lb08: the same 0 is also what a REAL PM5 sends BEFORE the athlete has pulled, and
        // this emitter used to publish a plausible pace there instead. Measured side by side on
        // 2026-08-20, pre-flywheel, same workout:
        //     a real PM5     FF 0A 00 00 00 00 00 00 00 00 …   InstPace 0x0000
        //     this emulator  FF 0A 30 00 00 00 78 00 D6 00 …   InstPace 0x0078 = 120
        // (and the 120 was not even the configured pace — config was 214, which the AvgPace field
        // in the same frame reported correctly). The hardware truth is already recorded on
        // SC-0wi8: 747 of 772 dumped 19-byte frames from the real erg carry InstPace 0x0000 and
        // none carry 0xFFFF.
        //
        // WHY A COSMETIC-LOOKING BYTE MATTERED: it silently changed which defect a sim run
        // exercised. SC-0wi8's device symptom is the app's pace gate anchoring on a slow FIRST
        // PULL; in the sim the gate never got that far, because it anchored on this pre-start
        // frame instead and then rejected every real sample from the other side. Same defect
        // class, different trigger — and a fix verified only against the sim's version would not
        // have proven the hardware one. An emulator that is wrong in a PLAUSIBLE direction makes
        // the harness agree with you for the wrong reason.
        //
        // Stroke rate follows the 0x0032 rule verbatim (SC-2rqd): instantaneous flywheel cadence,
        // so a rest-stroking athlete still shows, while the piece metrics stay 0.
        let instPace = rowingLive ? Int(currentPace) : 0
        let meanPace = rowingLive ? Int(avgPace()) : 0
        let ftmsStrokeRate = (isRowingPhase || isRestStroking) ? config.strokeRate : 0
        // Variant A: flags 0x0AFF (19B) — MoreData=1, stroke fields absent.
        var a: [UInt8] = [0xFF, 0x0A]
        a.append(UInt8(clamping: ftmsStrokeRate * 2))           // avg stroke rate ×0.5spm
        a += u24LE(Int(v.distance))                             // total distance, whole m
        a += u16LE(instPace)                                    // inst pace, whole s
        a += u16LE(meanPace)                                    // avg pace
        a += u16LE(watts)                                       // inst power
        a += u16LE(watts)                                       // avg power
        a += u16LE(dragFactor)                                  // resistance = drag
        a.append(config.strapPresent && currentHR > 0 && !hrGapActive ? UInt8(clamping: Int(currentHR)) : 0x00)
        a += u16LE(Int(v.elapsed))                              // elapsed, whole s
        emit(Self.ftmsRowerDataUUID, Data(a))
        // Variant B: flags 0x0100 (10B) — stroke rate + count, energy; perMin always 0xFF.
        var b: [UInt8] = [0x00, 0x01]
        b.append(UInt8(clamping: ftmsStrokeRate * 2))           // SC-lb08: same gate as variant A
        b += u16LE(strokeCount)
        b += u16LE(Int(energyKcal))
        b += u16LE(Int(wattsNow() * 3.44 + 300))
        b.append(0xFF)
        emit(Self.ftmsRowerDataUUID, Data(b))
    }

    /// 0x0039 — the 20-byte official end-of-workout summary. Fixed epoch DATE
    /// (2026-07-16, matching the calibration captures: word 0x3507) but an ADVANCING
    /// virtual wall clock for minute/hour, so consecutive pieces never collide in the
    /// app's revision/duplicate/merge logic (critique MAJOR).
    private func emitEndOfWorkoutSummary(_ piece: Piece) {
        // 20-byte layout is identical for distance/TIME/CAL (LOG15/LOG11); only the
        // workoutType byte and the elapsed/distance semantics differ. TIME uses
        // PIECE-INTERNAL values (baseline-relative — over the common terminated-
        // to-zero counters these equal the frozen wire values, bit-matching the
        // captured 50 46 00 / 6E 1E 00 pair). NB: no calorie count exists anywhere
        // in 0x0039 — erg-truth cal rides 0x003A, still unemitted (P3).
        let summaryType: UInt8
        let sumElapsed: Double
        let sumDistance: Double
        switch piece {
        case .distance:
            summaryType = 0x03
            sumElapsed = frozenElapsed
            sumDistance = frozenDistance
        case .time:
            summaryType = 0x05
            sumElapsed = frozenElapsed - pieceStartElapsed     // == target exactly
            sumDistance = frozenDistance - pieceStartDistance  // what THIS piece rowed
        case .calories:
            summaryType = 0x0A
            sumElapsed = frozenElapsed
            sumDistance = frozenDistance
        case .interval(let workMeters, _, let rounds):
            // SC-fadm: 0x0039 byte[17]=0x07 CONFIRMED by the 2026-07-20 clean capture (the
            // earlier "degenerate 0x03 zombie" worry was itself a post-terminate artifact — a
            // no-touch interval end-summary really carries 0x07). The interval summary rides the
            // CLEAN programmed distance (rounds × workMeters = 750.0m for a 3×250m), NOT the
            // monotonic overshoot cumulative (752-771m), which rides only the WIRE
            // totalWorkDistance (:0x0031). Elapsed is WORK-only (206.7s captured), NOT the
            // whole-session clock intervalTotalElapsed that includes rest.
            summaryType = 0x07
            sumElapsed = intervalWorkElapsed
            sumDistance = Double(rounds * workMeters)
        case .justRow:
            return  // Just Row: no summary (captured)
        }
        let virtualMinutes = totalTicks / 120
        let minute = UInt8(virtualMinutes % 60)
        let hour = UInt8((6 + virtualMinutes / 60) % 24)
        let endHR: UInt8 = config.strapPresent && currentHR > 0 ? UInt8(clamping: Int(currentHR)) : 0
        // Same pace formula for every type (LOG15 TIME 0x0039 verifies it); a
        // zero-distance piece legitimately logs 0xFFFF (corrupted-capture encoding).
        let paceTenths = sumElapsed > 0 && sumDistance > 0
            ? Int((sumElapsed / (sumDistance / 500.0)) * 10)
            : 0xFFFF

        var bytes: [UInt8] = []
        bytes += [0x07, 0x35]                  // log date word 0x3507 = 2026-07-16
        bytes.append(minute)
        bytes.append(hour)
        bytes += u24LE(Int(sumElapsed * 100))
        bytes += u24LE(Int(sumDistance * 10))
        bytes.append(UInt8(clamping: config.strokeRate))
        bytes.append(endHR)                    // ending HR: real when strap present
        bytes += [0x00, 0x00, 0x00]            // avg/min/max HR — ALWAYS 0 on this erg
        bytes.append(UInt8(clamping: max(dragFactor, 122)))
        bytes.append(0x00)                     // recovery HR (revision re-fire deferred)
        bytes.append(summaryType)              // workoutType: 0x03 / 0x05 / 0x0A
        bytes += u16LE(min(paceTenths, 0xFFFF))
        let hexOut = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let official = "🧪 VPM5 🏁 piece official: \(String(format: "%.1f", sumElapsed))s \(String(format: "%.1f", sumDistance))m summary=\(hexOut)"
        // SC-fadm: build the paired 0x003A Additional End Summary (erg-truth calories the
        // 0x0039 lacks, avg watts, split type/size/count, interval rest) sharing THIS 0x0039's
        // logEntryDate + logEntryTime (minute/hour) so the app's merged() dedup/pair fires.
        let additional = Data(buildAdditionalEndSummary(piece, minute: minute, hour: hour, sumElapsed: sumElapsed))
        if config.summaryDelaySeconds > 0 {
            // P2a: bytes + log line are frozen NOW (the erg's log memory); the
            // wire delivery waits out the tick countdown in servicePendingSummary.
            // Append, never overwrite: a piece ending inside another's hold
            // window queues its 0x0039 behind the held one (FIFO).
            let ticks = max(1, Int((config.summaryDelaySeconds / 0.5).rounded()))
            pendingSummaries.append((Data(bytes), additional, official, ticks))
            print("🧪 VPM5 ⏲️ 0x0039 (+0x003A) held for \(config.summaryDelaySeconds)s past logged (status frames keep flowing)")
        } else {
            deliverSummary(Data(bytes), additional: additional, official: official)
        }
    }

    /// SC-fadm: build the 19-byte 0x003A Additional End Summary paired to a 0x0039.
    /// Shares the 0x0039's logEntryDate (0x3507) + logEntryTime (minute,hour) so the app's
    /// merged() pairs them. Carries the erg-truth calories the 0x0039 lacks, average watts,
    /// split type/size/count, and interval rest. Field VALUES are the emulator's own physics
    /// (self-consistent), not the capture's fixed numbers (which were pace-specific).
    private func buildAdditionalEndSummary(_ piece: Piece, minute: UInt8, hour: UInt8, sumElapsed: Double) -> [UInt8] {
        let splitType: UInt8
        let splitSize: Int
        let splitCount: Int
        let restTime: Int
        switch piece {
        case .interval(let workMeters, let restSeconds, let rounds):
            splitType = 0x01                  // distance split (captured)
            splitSize = workMeters            // per-interval work meters (250 captured)
            splitCount = rounds               // PROGRAMMED count (3) — recorded even when the erg ran a zombie 4th
            restTime = restSeconds            // per-interval rest (30s captured)
        case .time(let seconds):
            splitType = 0x00                  // time split (captured): splitSize is SECONDS
            splitSize = seconds
            splitCount = 1
            restTime = 0
        case .distance(let meters):
            // Default-split-remainder, MODELED from 2 captured points (250m→250/1, 500m→400/2):
            // split = min(size, 400), count = ceil(size/split). Longer pieces are extrapolated.
            splitType = 0x01
            splitSize = min(max(1, meters), 400)
            splitCount = max(1, Int((Double(meters) / Double(splitSize)).rounded(.up)))
            restTime = 0
        case .calories:
            // Cal-piece 0x003A shape UNCAPTURED — modeled as one distance split over the meters
            // actually rowed (SC-fadm, flagged).
            splitType = 0x01
            splitSize = max(1, Int(frozenDistance))
            splitCount = 1
            restTime = 0
        case .justRow:
            splitType = 0x01; splitSize = 0; splitCount = 1; restTime = 0
        }
        let totalCal = Int(pieceEnergyTotal.rounded())
        let avgW = pieceWattSamples > 0 ? Int((pieceWattSum / Double(pieceWattSamples)).rounded()) : 0
        let avgCalHr = sumElapsed > 0 ? Int((Double(totalCal) * 3600.0 / sumElapsed).rounded()) : 0
        var b: [UInt8] = []
        b += [0x07, 0x35]                     // logEntryDate 0x3507 — MUST match the paired 0x0039
        b.append(minute)                      // logEntryTime low  (== 0x0039 byte[2])
        b.append(hour)                        // logEntryTime high (== 0x0039 byte[3])
        b.append(splitType)                   // byte 4
        b += u16LE(splitSize)                 // bytes 5-6
        b.append(UInt8(clamping: splitCount)) // byte 7
        b += u16LE(min(max(0, totalCal), 0xFFFF))   // bytes 8-9   total calories
        b += u16LE(min(max(0, avgW), 0xFFFF))       // bytes 10-11 average watts
        b += u24LE(0)                         // bytes 12-14 total rest distance (virtual athlete rests → 0)
        b += u16LE(min(max(0, restTime), 0xFFFF))   // bytes 15-16 interval rest time (s)
        b += u16LE(min(max(0, avgCalHr), 0xFFFF))   // bytes 17-18 avg cal/hr
        return b
    }

    private func deliverSummary(_ data: Data, additional: Data, official: String) {
        // The `official` line stays even when the frames are dropped: it is the ERG's own
        // log-memory record, which a dropped BLE notification does not erase (the piece is
        // still on the PM5's Memory menu). Suppressing it would model an erg that never
        // finished the piece — a different, and much louder, failure.
        print(official)
        // SC-7xs4 / SC-k4vu drop knobs, applied at the single choke point every summary
        // passes through (immediate AND delayed alike), so they compose with
        // -VirtualPM5SummaryDelay for free instead of fighting it.
        if config.summaryNeverArrives {
            print("🧪 VPM5 🕳️ 0x0039 DROPPED — end-of-workout summary NEVER delivered (SC-7xs4); the consumer's official time/distance/pace can never land, so any provisional/app-estimated marking is PERMANENT")
        } else {
            emit(Self.endSummaryUUID, data)
        }
        // SC-fadm: the paired 0x003A rides right behind the 0x0039 (same logEntryDate/time)
        // so the app's merged() can pair them into one PM5-verified result.
        if config.summaryNeverArrives || config.additionalSummaryNeverArrives {
            // The emitted-frame log line lives in the ELSE branch on purpose: a line claiming
            // a 0x003A went out when none did would make every log-grep oracle downstream
            // read a drop as a delivery.
            print("🧪 VPM5 🕳️ 0x003A DROPPED — additional end summary NEVER delivered (SC-7xs4); erg-truth calories, average watts, split count and total rest time can never merge")
        } else {
            emit(Self.additionalEndSummaryUUID, additional)
            print("🧪 VPM5 🏁 piece additional (0x003A): \(additional.map { String(format: "%02X", $0) }.joined(separator: " "))")
        }
        // P2c: the athlete starts the cooldown clock only after the app piece has
        // completed AND logged (its 0x0039 delivered). One-shot: the cooldown's
        // own summary lands here too but cooldownFired blocks a re-arm.
        if config.cooldownPieceMeters > 0, !cooldownFired, cooldownTicksUntilKeyed == nil {
            cooldownTicksUntilKeyed = cooldownWalkOverTicks  // ~10s: walk over, key the piece
            print("🧪 VPM5 🧊 cooldown countdown started (~10s continuously parked to keypad)")
        }
    }

    // MARK: - Helpers

    private var isRowingPhase: Bool {
        if case .rowing = phase { return true }
        return false
    }

    /// 0x0031 byte[7] intervalType per broadcast workoutType (captured): TIME
    /// pieces carry 0x00 (LOG15 — NOT 0x01), CAL pieces 0xFF (LOG11), everything
    /// else (distance/JustRow/idle) the P1 value 0x01. Keyed off the WIRE type so
    /// stale windows keep the previous piece's byte, like the counters. SC-7nqt.11:
    /// during interval REST (0x03) it flips to 0x02 REST (log16); interval WORK keeps 0x01
    /// DIST (log16) via the default. The work→rest BOUNDARY (0x09) also emits 0x02, but that
    /// is a MODELED choice — the 0x09 frame bytes are UNCAPTURED (SC-7nqt.5 re-validation gate).
    private func intervalTypeByte(for workoutType: UInt8, state: UInt8) -> UInt8 {
        if state == 0x03 || state == 0x09 { return 0x02 }  // interval rest (captured) / work→rest boundary (modeled)
        switch workoutType {
        case 0x05: return 0x00
        case 0x0A: return 0xFF
        default: return 0x01
        }
    }

    /// SC-flvf: a real PM5's live average pace is time-per-distance — elapsed / (distance/500),
    /// which inherently counts dead time — never the arithmetic mean of instantaneous paces
    /// (identical at one constant pace, ~6% flattering under a finishing kick). The pieceStart*
    /// baselines matter: a TIME piece runs over RETAINED counters (its arm never resets them),
    /// and during native intervals `elapsed`/`distance` are per-round, so this reads as the
    /// current-interval average — the 0x0033 "split" semantics. The 0x0039 summary computes its
    /// own pace from frozen totals and never calls this. Zero-distance fallback (pre-pull /
    /// armed): the historic tick-mean, then the configured base pace — byte-identical to the
    /// old pre-pull behavior (see the SC-lb08 side-by-side note in the FTMS emitter).
    private func avgPace() -> Double {
        let e = elapsed - pieceStartElapsed
        let d = distance - pieceStartDistance
        guard d > 0, e > 0 else {
            return paceSamples > 0 ? avgPaceAccumulator / Double(paceSamples) : config.paceSecondsPer500
        }
        return e / (d / 500.0)
    }

    private func strapByteFor0032() -> UInt8 {
        guard config.strapPresent, currentHR > 0, !hrGapActive else { return 0xFF }  // 0xFF = no belt (captured)
        return UInt8(clamping: Int(currentHR))
    }

    private func logTransition(_ message: String) {
        print("🧪 VPM5 🚦 \(message)")
    }
}
