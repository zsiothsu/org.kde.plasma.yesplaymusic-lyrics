const STATE_FILE = "state.json";
const LYRICS_FILE = "lyrics.json";
const HEARTBEAT_MS = 15000;

let heartbeatTimer = null;
let lyricsSeq = 0;
let currentLyricsRevision = "";

// Latest-wins serialized runners prevent concurrent writes or out-of-order overwrites.
function createLatestRunner(task) {
  let activePromise = null;
  let pending = false;
  let latestArg;

  return function enqueue(arg) {
    latestArg = arg;
    pending = true;
    if (activePromise) return activePromise;

    activePromise = (async () => {
      try {
        while (pending) {
          pending = false;
          const nextArg = latestArg;
          latestArg = undefined;
          try {
            await task(nextArg);
          } catch (err) {
            console.error("bridge task failed:", err);
          }
        }
      } finally {
        activePromise = null;
      }
    })();
    return activePromise;
  };
}

function stopHeartbeat() {
  if (heartbeatTimer !== null) {
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
  }
}

function syncHeartbeat(hasTrack) {
  if (hasTrack) {
    if (heartbeatTimer === null) {
      heartbeatTimer = setInterval(() => {
        scheduleStateWrite();
      }, HEARTBEAT_MS);
    }
  } else {
    stopHeartbeat();
  }
}

async function writeJson(name, data) {
  await host.files.write(name, JSON.stringify(data));
}

const scheduleStateWrite = createLatestRunner(async (fallbackEvent) => {
  let snapshot = null;
  try {
    snapshot = await host.player.current();
  } catch (err) {
    console.error("host.player.current failed:", err);
  }

  if (!snapshot && fallbackEvent) {
    snapshot = {
      track: fallbackEvent.track ?? null,
      playing: Boolean(fallbackEvent.playing),
      position: typeof fallbackEvent.position === "number" ? fallbackEvent.position : 0,
      duration: fallbackEvent.track?.duration ?? 0,
      updatedAt: Date.now(),
    };
  }

  if (!snapshot) return;

  // Keep heartbeat alive whenever a track is loaded (playing or paused)
  // so the Plasma widget can detect if YesPlayMusic exits while paused.
  syncHeartbeat(snapshot.track !== null);

  await writeJson(STATE_FILE, {
    ...snapshot,
    pid: host.pid,
    writtenAt: Date.now(),
    heartbeatMs: HEARTBEAT_MS,
    lyricsRevision: currentLyricsRevision,
  });
});

const scheduleLyricsWrite = createLatestRunner(async (snapshot) => {
  let payload = snapshot;
  if (!payload) {
    try {
      payload = await host.player.lyrics();
    } catch (err) {
      console.error("host.player.lyrics failed:", err);
      return;
    }
  }

  const now = Date.now();
  const revision = `${now}-${++lyricsSeq}`;
  await writeJson(LYRICS_FILE, {
    ...payload,
    updatedAt: now,
    lyricsRevision: revision,
  });

  currentLyricsRevision = revision;
  scheduleStateWrite();
});

// Initial snapshot after module load (avoid work at top-level evaluation).
setTimeout(() => {
  scheduleLyricsWrite();
  scheduleStateWrite();
}, 0);

export async function playback(event) {
  await scheduleStateWrite(event);
}

export async function lyricsChanged(snapshot) {
  await scheduleLyricsWrite(snapshot);
}
