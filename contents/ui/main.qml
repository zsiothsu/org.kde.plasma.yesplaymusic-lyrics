import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.plasmoid

import "lyrics.js" as Json_lyrics

PlasmoidItem {
    id: root

    /*****************************************************************************
     *                             configurations                                *
     *****************************************************************************/
    readonly property int config_flush_time: Math.max(10, Plasmoid.configuration.flush_time)
    readonly property int config_time_offset: Plasmoid.configuration.time_offset
    readonly property string config_text_color: Plasmoid.configuration.text_color || "white"
    readonly property string config_text_font: Plasmoid.configuration.text_font
    readonly property font resolvedFont: config_text_font ? config_text_font : Kirigami.Theme.defaultFont
    readonly property string cfg_first_language: Plasmoid.configuration.first_language
    readonly property string cfg_second_language: Plasmoid.configuration.second_language
    readonly property string cfg_second_language_wrapping: Plasmoid.configuration.second_language_wrapping
    readonly property string cfg_text_align: Plasmoid.configuration.text_align
    readonly property int resolvedAlignment: cfg_text_align === "Center" ? Text.AlignHCenter :
            cfg_text_align === "Right" ? Text.AlignRight :
            Text.AlignLeft
    readonly property string cfg_api_mode: Plasmoid.configuration.api_mode || "v3"
    readonly property string cfg_data_dir: Plasmoid.configuration.data_dir

    /*****************************************************************************
     *                               main layout                                 *
     *****************************************************************************/
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    compactRepresentation: fullRepresentation
    preferredRepresentation: fullRepresentation
    fullRepresentation: Item {
        id: container

        Layout.preferredWidth: Math.max(lyric_line.implicitWidth, lyric_second_line.visible ? lyric_second_line.implicitWidth : 0)
        Layout.preferredHeight: lyric_second_line.visible
            ? (lyric_line.implicitHeight + lyric_second_line.implicitHeight + contentLayout.spacing)
            : lyric_line.implicitHeight

        readonly property bool isLegacyMode: root.cfg_api_mode === "legacy"
        readonly property string bridgePluginId: "plasma.lyrics-bridge"
        readonly property int stateStaleMs: 90000
        readonly property int durationGraceMs: 15000
        readonly property string introSentinel: "__INTRO__"

        property var currentState: null
        property string currentTrackKey: ""
        property string activeBridgeDir: ""
        property bool bridgePidAlive: true
        property int observedDeadPid: -1
        property double observedDeadFreshAt: -1
        property bool pidCheckUnsupported: false
        property string lyricsLoadedKey: ""
        property string lyricsLoadedRevision: ""
        property string pendingLyricsTrackKey: ""
        property bool lyricsLoading: false
        property bool puremusic: false
        property var originalLines: []
        property var translatedLines: []
        property var romajiLines: []
        property int readFailCount: 0
        property bool stateRequestInFlight: false
        property bool lyricsRequestInFlight: false

        onVisibleChanged: {
            if (visible) {
                if (isLegacyMode) {
                    pollLegacyPlayer();
                } else {
                    pollV3State();
                }
            }
        }

        Connections {
            target: root
            function onCfg_data_dirChanged() {
                if (!container.isLegacyMode) {
                    container.resetAll();
                    container.pollV3State();
                }
            }
            function onCfg_api_modeChanged() {
                container.resetAll();
                if (container.isLegacyMode) {
                    container.pollLegacyPlayer();
                } else {
                    container.pollV3State();
                }
            }
        }

        ColumnLayout {
            id: contentLayout
            anchors.fill: parent
            spacing: 5

            Label {
                id: lyric_line
                Layout.fillWidth: true
                text: ""
                color: root.config_text_color
                horizontalAlignment: root.resolvedAlignment
                verticalAlignment: Text.AlignVCenter
                font: root.resolvedFont
            }

            Label {
                id: lyric_second_line
                Layout.fillWidth: true
                visible: root.cfg_second_language_wrapping !== "disable" && text !== ""
                opacity: visible ? 1 : 0
                text: ""
                color: root.config_text_color
                horizontalAlignment: root.resolvedAlignment
                verticalAlignment: Text.AlignVCenter
                font: root.resolvedFont
                Behavior on opacity {
                    NumberAnimation {
                        duration: 250
                    }
                }
            }
        }

        // Read local bridge JSON files via Plasma5Support executable DataSource,
        // because Qt 6 disables XMLHttpRequest GET on file:// URLs by default.
        Plasma5Support.DataSource {
            id: stateExecSource
            engine: "executable"
            connectedSources: []
            onNewData: function (sourceName, data) {
                disconnectSource(sourceName);
                container.stateRequestInFlight = false;
                if (container.isLegacyMode) return;

                const exitCode = data["exit code"];
                const stdout = data["stdout"] || "";
                if (exitCode !== 0 || !stdout) {
                    container.handleV3StateReadError();
                    return;
                }

                const nlIdx = stdout.indexOf("\n");
                if (nlIdx === -1) {
                    container.handleV3StateReadError();
                    return;
                }

                const header = stdout.substring(0, nlIdx);
                const tabIdx = header.lastIndexOf("\t");
                const dir = (tabIdx !== -1 ? header.substring(0, tabIdx) : header).trim();
                const pidAliveFlag = tabIdx !== -1 ? (header.substring(tabIdx + 1).trim() === "1") : true;
                const jsonText = stdout.substring(nlIdx + 1);
                if (dir) {
                    container.activeBridgeDir = dir;
                }
                container.bridgePidAlive = pidAliveFlag;
                container.handleV3StatePayload(jsonText);
            }
        }

        Plasma5Support.DataSource {
            id: lyricsExecSource
            engine: "executable"
            connectedSources: []
            onNewData: function (sourceName, data) {
                disconnectSource(sourceName);
                container.lyricsRequestInFlight = false;
                if (container.isLegacyMode) return;

                const exitCode = data["exit code"];
                const stdout = data["stdout"] || "";
                if (exitCode !== 0 || !stdout) {
                    return;
                }
                container.handleV3LyricsPayload(stdout, container.pendingLyricsTrackKey);
            }
        }

        // v3 mode: poll bridge state.json at a low frequency (no heavy I/O).
        Timer {
            id: statePollTimer
            interval: 500
            running: !container.isLegacyMode
            repeat: true
            triggeredOnStart: true
            onTriggered: container.pollV3State()
        }

        // v3 mode: render lyrics in memory using estimated playback progress.
        Timer {
            id: renderTimer
            interval: root.config_flush_time
            running: !container.isLegacyMode
            repeat: true
            onTriggered: container.renderLyrics()
        }

        // Legacy mode: poll local HTTP API http://127.0.0.1:27232/player.
        Timer {
            id: legacyPollTimer
            interval: root.config_flush_time
            running: container.isLegacyMode
            repeat: true
            triggeredOnStart: true
            onTriggered: container.pollLegacyPlayer()
        }

        function urlToLocalPath(u) {
            let s = String(u || "");
            if (s.indexOf("file://") === 0) {
                s = s.substring(7);
                try {
                    s = decodeURIComponent(s);
                } catch (e) {}
            }
            return s.replace(/\/+$/, "");
        }

        function shellQuote(s) {
            return "'" + String(s).replace(/'/g, "'\\''") + "'";
        }

        function getCandidateBridgeDirs() {
            let custom = (root.cfg_data_dir || "").trim();
            if (custom.length > 0) {
                if (custom.indexOf("~/") === 0) {
                    const homePath = urlToLocalPath(StandardPaths.writableLocation(StandardPaths.HomeLocation));
                    custom = homePath + custom.substring(1);
                } else {
                    custom = urlToLocalPath(custom);
                }
                return [custom];
            }
            const configHome = urlToLocalPath(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation));
            const dataHome = urlToLocalPath(StandardPaths.writableLocation(StandardPaths.GenericDataLocation));
            return [
                configHome + "/YesPlayMusic-go/plugin-data/" + bridgePluginId + "/files",
                dataHome + "/YesPlayMusic/plugin-data/" + bridgePluginId + "/files"
            ];
        }

        function buildStateReadCommand() {
            const dirs = getCandidateBridgeDirs();
            let selectDirCmd = "";
            if (dirs.length === 1) {
                const qd = shellQuote(dirs[0]);
                selectDirCmd = "d=" + qd + "; [ -f \"$d/state.json\" ] || exit 1; ";
            } else {
                const qd1 = shellQuote(dirs[0]);
                const qd2 = shellQuote(dirs[1]);
                selectDirCmd = "d1=" + qd1 + "; d2=" + qd2 + "; f1=\"$d1/state.json\"; f2=\"$d2/state.json\"; "
                    + "if [ -f \"$f1\" ] && [ -f \"$f2\" ]; then "
                    + "if [ \"$f2\" -nt \"$f1\" ]; then d=\"$d2\"; else d=\"$d1\"; fi; "
                    + "elif [ -f \"$f1\" ]; then d=\"$d1\"; "
                    + "elif [ -f \"$f2\" ]; then d=\"$d2\"; "
                    + "else exit 1; fi; ";
            }
            return selectDirCmd
                + "s=$(cat \"$d/state.json\") || exit 1; "
                + "case \"$s\" in *'\"pid\":'*) p=${s##*'\"pid\":'}; p=${p#\"${p%%[! ]*}\"}; p=${p%%[!0-9]*};; *) p=\"\";; esac; "
                + "if [ -n \"$p\" ] && kill -0 \"$p\" 2>/dev/null; then alive=1; else alive=0; fi; "
                + "printf '%s\\t%s\\n%s\\n' \"$d\" \"$alive\" \"$s\"";
        }

        function getTrackKey(track) {
            if (!track) return "";
            const source = track.source ? String(track.source) : "";
            const id = (track.id !== undefined && track.id !== null) ? String(track.id) : "";
            const name = track.name ? String(track.name) : "";
            return source + ":" + id + ":" + name;
        }

        function formatArtists(track) {
            if (!track || !track.artists || !track.artists.length) return "";
            const names = [];
            for (let i = 0; i < track.artists.length; i++) {
                if (track.artists[i] && track.artists[i].name) {
                    names.push(track.artists[i].name);
                }
            }
            return names.join("/");
        }

        function setDisplay(firstText, secondText) {
            if (lyric_line.text !== firstText) {
                lyric_line.text = firstText;
            }
            if (lyric_second_line.text !== secondText) {
                lyric_second_line.text = secondText;
            }
        }

        function clearLyricsCache() {
            lyricsLoadedKey = "";
            lyricsLoadedRevision = "";
            lyricsLoading = false;
            puremusic = false;
            originalLines = [];
            translatedLines = [];
            romajiLines = [];
        }

        function resetAll() {
            currentState = null;
            currentTrackKey = "";
            activeBridgeDir = "";
            bridgePidAlive = true;
            observedDeadPid = -1;
            observedDeadFreshAt = -1;
            pidCheckUnsupported = false;
            pendingLyricsTrackKey = "";
            readFailCount = 0;
            stateRequestInFlight = false;
            lyricsRequestInFlight = false;
            clearLyricsCache();
            setDisplay("", "");
        }

        function readTextResource(url, acceptZeroStatus, onSuccess, onError) {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", url, true);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE) return;
                const okStatus = (xhr.status === 200) || (acceptZeroStatus && xhr.status === 0);
                if (okStatus && xhr.responseText) {
                    onSuccess(xhr.responseText);
                } else {
                    onError();
                }
            };
            xhr.send(null);
        }

        /*************************************************************************
         *                      v3.1+ Plugin Bridge Mode                         *
         *************************************************************************/
        function pollV3State() {
            if (isLegacyMode || stateRequestInFlight) return;
            stateRequestInFlight = true;
            stateExecSource.connectSource(buildStateReadCommand());
        }

        function handleV3StateReadError() {
            readFailCount++;
            if (readFailCount >= 5) {
                resetAll();
            }
        }

        function handleV3StatePayload(text) {
            let state = null;
            try {
                state = JSON.parse(text);
            } catch (e) {
                return;
            }

            readFailCount = 0;
            currentState = state;

            const statePid = (typeof state.pid === "number" && state.pid > 0) ? Math.floor(state.pid) : 0;
            const freshAt = (typeof state.writtenAt === "number")
                ? state.writtenAt
                : ((typeof state.updatedAt === "number") ? state.updatedAt : 0);

            if (statePid > 0) {
                if (bridgePidAlive) {
                    pidCheckUnsupported = false;
                    observedDeadPid = -1;
                    observedDeadFreshAt = -1;
                } else if (activeBridgeDir.indexOf("/.var/app/") !== -1) {
                    // Flatpak sandbox uses an isolated PID namespace; fall back to heartbeat staleness.
                    pidCheckUnsupported = true;
                } else if (observedDeadPid === statePid && freshAt > observedDeadFreshAt && observedDeadFreshAt > 0) {
                    // File keeps updating while kill -0 fails -> container/PID namespace mismatch.
                    pidCheckUnsupported = true;
                } else if (observedDeadPid !== statePid) {
                    observedDeadPid = statePid;
                    observedDeadFreshAt = freshAt;
                }
            }

            if (!state || !state.track || (statePid > 0 && !bridgePidAlive && !pidCheckUnsupported)) {
                currentState = null;
                currentTrackKey = "";
                clearLyricsCache();
                setDisplay("", "");
                return;
            }

            const trackKey = getTrackKey(state.track);
            const stateLyricsRev = (typeof state.lyricsRevision === "string") ? state.lyricsRevision : "";
            if (trackKey !== currentTrackKey) {
                currentTrackKey = trackKey;
                clearLyricsCache();
                fetchV3Lyrics(trackKey);
            } else if (lyricsLoadedKey !== trackKey || lyricsLoading || (stateLyricsRev !== "" && stateLyricsRev !== lyricsLoadedRevision)) {
                fetchV3Lyrics(trackKey);
            }

            renderLyrics();
        }

        function fetchV3Lyrics(expectedTrackKey) {
            if (isLegacyMode || lyricsRequestInFlight || !activeBridgeDir) return;
            lyricsRequestInFlight = true;
            pendingLyricsTrackKey = expectedTrackKey;
            const qf = shellQuote(activeBridgeDir + "/lyrics.json");
            lyricsExecSource.connectSource("[ -f " + qf + " ] && cat " + qf);
        }

        function handleV3LyricsPayload(text, expectedTrackKey) {
            let snapshot = null;
            try {
                snapshot = JSON.parse(text);
            } catch (e) {
                return;
            }
            if (!snapshot || !snapshot.track) return;

            const snapKey = getTrackKey(snapshot.track);
            if (snapKey !== expectedTrackKey || snapKey !== currentTrackKey) {
                return;
            }

            lyricsLoading = Boolean(snapshot.loading);
            const parsed = parseV3LyricsSnapshot(snapshot);
            puremusic = false;
            originalLines = parsed.original;
            translatedLines = parsed.translated;
            romajiLines = [];

            if (!lyricsLoading) {
                lyricsLoadedKey = snapKey;
                lyricsLoadedRevision = (typeof snapshot.lyricsRevision === "string") ? snapshot.lyricsRevision : "";
            }

            renderLyrics();
        }

        /*************************************************************************
         *                      Legacy HTTP API Mode                             *
         *************************************************************************/
        function pollLegacyPlayer() {
            if (!isLegacyMode || stateRequestInFlight) return;
            stateRequestInFlight = true;

            readTextResource(
                "http://127.0.0.1:27232/player",
                false,
                function (text) {
                    stateRequestInFlight = false;
                    if (!isLegacyMode) return;

                    let obj = null;
                    try {
                        obj = JSON.parse(text);
                    } catch (e) {
                        return;
                    }

                    if (!obj || !obj.currentTrack || obj.currentTrack.id === undefined || obj.currentTrack.id === null) {
                        currentTrackKey = "";
                        currentState = null;
                        clearLyricsCache();
                        setDisplay("", "");
                        return;
                    }

                    readFailCount = 0;

                    const rawArtists = obj.currentTrack.ar || [];
                    const artists = [];
                    for (let i = 0; i < rawArtists.length; i++) {
                        if (rawArtists[i] && rawArtists[i].name) {
                            artists.push({ name: rawArtists[i].name });
                        }
                    }

                    const track = {
                        source: "legacy",
                        id: String(obj.currentTrack.id),
                        name: obj.currentTrack.name || "",
                        artists: artists
                    };

                    const progressSec = (typeof obj.progress === "number") ? obj.progress : 0;
                    currentState = {
                        track: track,
                        playing: false,
                        position: progressSec * 1000,
                        duration: 0,
                        updatedAt: Date.now()
                    };

                    const trackKey = getTrackKey(track);
                    if (trackKey !== currentTrackKey) {
                        currentTrackKey = trackKey;
                        clearLyricsCache();
                        fetchLegacyLyrics(track.id, trackKey);
                    } else if (lyricsLoadedKey !== trackKey) {
                        fetchLegacyLyrics(track.id, trackKey);
                    }

                    renderLyrics();
                },
                function () {
                    stateRequestInFlight = false;
                    if (!isLegacyMode) return;
                    readFailCount++;
                    if (readFailCount >= 5) {
                        resetAll();
                    }
                }
            );
        }

        function fetchLegacyLyrics(trackId, expectedTrackKey) {
            if (!isLegacyMode || lyricsRequestInFlight) return;
            lyricsRequestInFlight = true;

            readTextResource(
                "http://127.0.0.1:10754/lyric?id=" + encodeURIComponent(trackId),
                false,
                function (rawJson) {
                    lyricsRequestInFlight = false;
                    if (!isLegacyMode || expectedTrackKey !== currentTrackKey) return;

                    const extracted = extractLegacyLyrics(rawJson);
                    puremusic = extracted.puremusic;
                    originalLines = parseLrcText(extracted.original);
                    translatedLines = parseLrcText(extracted.translated);
                    romajiLines = parseLrcText(extracted.romaji);
                    lyricsLoadedKey = expectedTrackKey;

                    renderLyrics();
                },
                function () {
                    lyricsRequestInFlight = false;
                }
            );
        }

        function extractLegacyLyrics(rawJson) {
            // Try standard JSON.parse first; fall back to manual extraction for malformed responses.
            try {
                const parsed = JSON.parse(rawJson);
                return {
                    original: (parsed && parsed.lrc && parsed.lrc.lyric) ? String(parsed.lrc.lyric) : "",
                    translated: (parsed && parsed.tlyric && parsed.tlyric.lyric) ? String(parsed.tlyric.lyric) : "",
                    romaji: (parsed && parsed.romalrc && parsed.romalrc.lyric) ? String(parsed.romalrc.lyric) : "",
                    puremusic: Boolean(parsed && parsed.pureMusic)
                };
            } catch (e) {
                const pureMatch = /"pureMusic"\s*:\s*true/.exec(rawJson);
                return {
                    original: extractLegacyField(rawJson, "\"lrc\":"),
                    translated: extractLegacyField(rawJson, "\"tlyric\":"),
                    romaji: extractLegacyField(rawJson, "\"romalrc\":"),
                    puremusic: Boolean(pureMatch)
                };
            }
        }

        function extractLegacyField(rawJson, keyToken) {
            const idx = rawJson.indexOf(keyToken);
            if (idx === -1) return "";
            let sub = rawJson.substring(idx + keyToken.length);
            const lyricMatch = /"lyric"\s*:\s*"/.exec(sub);
            if (!lyricMatch) return "";
            sub = sub.substring(lyricMatch.index + lyricMatch[0].length);

            let end = -1;
            for (let i = 0; i < sub.length; i++) {
                if (sub[i] === '\\') {
                    i++;
                } else if (sub[i] === '"') {
                    end = i;
                    break;
                }
            }
            if (end <= 0) return "";

            return sub.substring(0, end)
                .replace(/\\n/g, "\n")
                .replace(/\\"/g, "\"")
                .replace(/\\\\/g, "\\");
        }

        /*************************************************************************
         *                      Shared Parsing & Rendering                       *
         *************************************************************************/
        function parseLrcText(lrcText) {
            if (!lrcText || typeof lrcText !== "string") return [];
            const LyricsCtor = (typeof Lyrics === "function") ? Lyrics : Json_lyrics.Lyrics;
            if (typeof LyricsCtor !== "function") return [];

            try {
                const lyricObj = new LyricsCtor(lrcText);
                if (!lyricObj || !lyricObj.lyrics_all || !lyricObj.lyrics_all.length) {
                    return [];
                }
                const offsetMs = (typeof lyricObj.timestamp_offset === "number")
                    ? lyricObj.timestamp_offset * 1000
                    : 0;
                const result = [];
                for (let i = 0; i < lyricObj.lyrics_all.length; i++) {
                    const entry = lyricObj.lyrics_all[i];
                    const text = entry && entry.text ? String(entry.text).trim() : "";
                    if (text.length > 0 && typeof entry.timestamp === "number") {
                        result.push({
                            start: entry.timestamp * 1000 - offsetMs,
                            text: text
                        });
                    }
                }
                result.sort(function (a, b) { return a.start - b.start; });
                return result;
            } catch (e) {
                return [];
            }
        }

        function parseV3LyricsSnapshot(snapshot) {
            let original = [];
            let translated = [];

            if (!snapshot || !snapshot.lyrics) {
                return { original: original, translated: translated };
            }

            const lyr = snapshot.lyrics;

            if (Array.isArray(lyr.lines) && lyr.lines.length > 0) {
                for (let i = 0; i < lyr.lines.length; i++) {
                    const item = lyr.lines[i];
                    if (!item || typeof item.start !== "number") continue;

                    let origText = item.text ? String(item.text).trim() : "";
                    if (origText.length === 0 && Array.isArray(item.words) && item.words.length > 0) {
                        const wordParts = [];
                        for (let w = 0; w < item.words.length; w++) {
                            if (item.words[w] && item.words[w].text) {
                                wordParts.push(String(item.words[w].text));
                            }
                        }
                        origText = wordParts.join("").trim();
                    }
                    if (origText.length > 0) {
                        original.push({ start: item.start, text: origText });
                    }

                    const transText = item.translation ? String(item.translation).trim() : "";
                    if (transText.length > 0) {
                        translated.push({ start: item.start, text: transText });
                    }
                }
                original.sort(function (a, b) { return a.start - b.start; });
                translated.sort(function (a, b) { return a.start - b.start; });
            }

            if (original.length === 0 && lyr.lrc) {
                original = parseLrcText(lyr.lrc);
            }
            if (translated.length === 0 && lyr.translation) {
                translated = parseLrcText(lyr.translation);
            }

            return { original: original, translated: translated };
        }

        function findLineAt(lines, timeMs) {
            if (!lines || lines.length === 0) return "";
            if (timeMs < lines[0].start) return introSentinel;

            let lo = 0;
            let hi = lines.length - 1;
            let ans = 0;
            while (lo <= hi) {
                const mid = (lo + hi) >> 1;
                if (lines[mid].start <= timeMs) {
                    ans = mid;
                    lo = mid + 1;
                } else {
                    hi = mid - 1;
                }
            }
            return lines[ans].text;
        }

        function getEstimatedPositionMs(state, nowMs) {
            const basePos = (typeof state.position === "number") ? state.position : 0;
            if (!state.playing) {
                return basePos;
            }
            const updatedAt = (typeof state.updatedAt === "number") ? state.updatedAt : nowMs;
            const elapsed = Math.max(0, nowMs - updatedAt);
            return basePos + elapsed;
        }

        function renderLyrics() {
            if (!currentState || !currentState.track) {
                setDisplay("", "");
                return;
            }

            const nowMs = Date.now();
            const updatedAt = (typeof currentState.updatedAt === "number") ? currentState.updatedAt : nowMs;
            const hasWrittenAt = (typeof currentState.writtenAt === "number");
            const lastFreshAt = hasWrittenAt ? currentState.writtenAt : updatedAt;
            const staleThresholdMs = (typeof currentState.heartbeatMs === "number" && currentState.heartbeatMs > 0)
                ? Math.max(15000, currentState.heartbeatMs * 3)
                : stateStaleMs;
            const estimatedMs = getEstimatedPositionMs(currentState, nowMs);
            const durationMs = (typeof currentState.duration === "number" && currentState.duration > 0)
                ? currentState.duration
                : ((currentState.track && typeof currentState.track.duration === "number") ? currentState.track.duration : 0);

            // v3 mode: detect stale playback state when YesPlayMusic exits (playing or paused).
            if (!isLegacyMode) {
                if ((hasWrittenAt || currentState.playing) && (nowMs - lastFreshAt) > staleThresholdMs) {
                    setDisplay("", "");
                    return;
                }
                if (currentState.playing && durationMs > 0 && estimatedMs > (durationMs + durationGraceMs)) {
                    setDisplay("", "");
                    return;
                }
            }

            const trackName = currentState.track.name || "";
            const artistName = formatArtists(currentState.track);
            const wrapSecond = root.cfg_second_language_wrapping !== "disable";

            const fallbackFirst = wrapSecond
                ? trackName
                : (artistName ? (trackName + " - " + artistName) : trackName);
            const fallbackSecond = wrapSecond ? artistName : "";

            const hasOriginal = originalLines.length > 0;
            const hasTranslated = translatedLines.length > 0;
            const hasRomaji = romajiLines.length > 0;

            if (puremusic || (!hasOriginal && !hasTranslated && !hasRomaji)) {
                setDisplay(fallbackFirst, fallbackSecond);
                return;
            }

            let firstType = "";
            let firstSource = null;
            if (root.cfg_first_language === "romaji" && hasRomaji) {
                firstType = "romaji";
                firstSource = romajiLines;
            } else if (root.cfg_first_language === "translated" && hasTranslated) {
                firstType = "translated";
                firstSource = translatedLines;
            } else if (hasOriginal) {
                firstType = "original";
                firstSource = originalLines;
            } else if (hasTranslated) {
                firstType = "translated";
                firstSource = translatedLines;
            } else {
                firstType = "romaji";
                firstSource = romajiLines;
            }

            let secondSource = null;
            if (root.cfg_second_language === "romaji" && hasRomaji && firstType !== "romaji") {
                secondSource = romajiLines;
            } else if (root.cfg_second_language === "translated" && hasTranslated && firstType !== "translated") {
                secondSource = translatedLines;
            } else if (root.cfg_second_language === "original" && hasOriginal && firstType !== "original") {
                secondSource = originalLines;
            }

            const realTimeMs = estimatedMs + root.config_time_offset;
            const firstLine = findLineAt(firstSource, realTimeMs);

            if (!firstLine || firstLine === introSentinel) {
                setDisplay(fallbackFirst, fallbackSecond);
                return;
            }

            let outFirst = firstLine;
            let outSecond = "";

            if (secondSource) {
                const secondLine = findLineAt(secondSource, realTimeMs);
                if (secondLine && secondLine !== introSentinel) {
                    if (wrapSecond) {
                        outSecond = secondLine;
                    } else {
                        outFirst = outFirst + " " + secondLine;
                    }
                }
            }

            setDisplay(outFirst, outSecond);
        }
    }
}
