import Darwin
import Foundation
import SwiftUI

enum AgentKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude
    case antigravity
    case gemini
    case codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Orca / Antigravity"
        case .gemini: return "Gemini CLI"
        case .codex: return "Codex"
        }
    }

    var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .codex: return "Codex"
        }
    }
}

struct AgentTokenBreakdown: Sendable, Equatable {
    var input: Int64 = 0
    var output: Int64 = 0
    var cacheCreation: Int64 = 0
    var cacheRead: Int64 = 0

    var directTotal: Int64 { input + output }
    var allTotal: Int64 { input + output + cacheCreation + cacheRead }

    mutating func add(_ rec: AgentUsageRecord) {
        input += rec.input
        output += rec.output
        cacheCreation += rec.cacheCreation
        cacheRead += rec.cacheRead
    }
}

struct AgentWindowStats: Sendable, Equatable {
    var tokens = AgentTokenBreakdown()
    var requests: Int = 0
    var sessions: Int = 0
}

struct AgentUsageRecord: Sendable, Equatable {
    let dedupeKey: String
    let agent: AgentKind
    let model: String
    let sessionId: String
    let timestamp: Date
    let input: Int64
    let output: Int64
    let cacheCreation: Int64
    let cacheRead: Int64
}

struct AgentRateLimitWarning: Sendable, Equatable, Identifiable {
    var id: String { "\(agent.rawValue):\(Int(occurredAt.timeIntervalSince1970)):\(sourceFile ?? "")" }
    let agent: AgentKind
    let agentLabel: String
    var active: Bool
    let message: String
    let rateLimitType: String?
    let occurredAt: Date
    let resetsAt: Date?
    let sourceFile: String?
}

struct AgentSourceSummary: Sendable, Equatable, Identifiable {
    var id: String { agent.rawValue }
    let agent: AgentKind
    let label: String
    let available: Bool
    let last5h: AgentWindowStats
    let today: AgentWindowStats
    let totalSessionsSeen: Int
    let activeSessions: Int
    let lastActivityAt: Date?
    let activeRateLimit: AgentRateLimitWarning?
}

struct AgentModelUsage: Sendable, Equatable, Identifiable {
    var id: String { "\(agent.rawValue):\(model)" }
    let agent: AgentKind
    let agentLabel: String
    let model: String
    let last5h: AgentWindowStats
    let today: AgentWindowStats
    let lastActivityAt: Date?
}

struct AgentQuotaReading: Sendable, Equatable, Identifiable {
    var id: String { key }
    let key: String
    let label: String
    let usedPercent: Double
    let windowMinutes: Int
    let recordedAt: Date
    let resetsAt: Date?
}

struct AgentOrcaStats: Sendable, Equatable {
    let totalAgentsSpawned: Int
    let totalAgentTimeMs: Int64
}

struct AgentUsageSnapshot: Sendable, Equatable {
    let scannedAt: Date
    let hasDetectedAgents: Bool
    let last5h: AgentWindowStats
    let today: AgentWindowStats
    let totalSessionsSeen: Int
    let activeSessions: Int
    let agents: [AgentSourceSummary]
    let models: [AgentModelUsage]
    let rateLimits: [AgentRateLimitWarning]
    let quotaReadings: [AgentQuotaReading]
    let orcaStats: AgentOrcaStats?

    var activeRateLimits: [AgentRateLimitWarning] {
        rateLimits.filter(\.active)
    }

    static let empty = AgentUsageSnapshot(
        scannedAt: .distantPast,
        hasDetectedAgents: false,
        last5h: AgentWindowStats(),
        today: AgentWindowStats(),
        totalSessionsSeen: 0,
        activeSessions: 0,
        agents: [],
        models: [],
        rateLimits: [],
        quotaReadings: [],
        orcaStats: nil
    )
}

enum AgentUsageFormatter {
    static func compactTokens(_ count: Int64) -> String {
        let n = max(0, count)
        if n >= 1_000_000_000 {
            return String(format: "%.2fB", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1_000_000_000)
        }
        if n >= 10_000_000 {
            return String(format: "%.1fM", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1_000_000)
        }
        if n >= 1_000_000 {
            return String(format: "%.2fM", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1_000_000)
        }
        if n >= 10_000 {
            return String(format: "%.0fK", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1_000)
        }
        if n >= 1_000 {
            return String(format: "%.1fK", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1_000)
        }
        return "\(n)"
    }

    static func countdown(until resetsAt: Date?, occurredAt: Date, now: Date) -> String? {
        let target = resetsAt ?? occurredAt.addingTimeInterval(AgentUsageScanner.fiveHoursSeconds)
        let remaining = target.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        let totalMinutes = Int(ceil(remaining / 60))
        if totalMinutes < 1 { return "<1m" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    static func shortModelName(_ model: String) -> String {
        var name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("models/") {
            name = String(name.dropFirst("models/".count))
        }
        // 去掉常见日期后缀 (如 -20250929), 让窄菜单栏卡片里更清晰
        if let range = name.range(of: #"-\d{8}$"#, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }
}

/// 单个日志文件的增量解析缓存 (按路径 + mtime + 字节偏移增量读取)
struct AgentCachedFileState: Sendable {
    var mtime: TimeInterval = 0
    var fileSize: UInt64 = 0
    var byteOffset: UInt64 = 0
    var lineCount: Int = 0
    var recordsByKey: [String: AgentUsageRecord] = [:]
    var orderedRecords: [AgentUsageRecord] = []
    var rateLimits: [AgentRateLimitWarning] = []
    // Codex 增量解析上下文 (用于跨增量延续 sessionId / model / cumulative delta)
    var codexSessionId: String = ""
    var codexCurrentModel: String = "codex"
    var codexPrevInput: Int64 = 0
    var codexPrevCached: Int64 = 0
    var codexPrevOutput: Int64 = 0
}

typealias AgentScanCache = [String: AgentCachedFileState]

enum AgentUsageScanner {
    static let fiveHoursSeconds: TimeInterval = 5 * 60 * 60
    static let staleFileSeconds: TimeInterval = 48 * 60 * 60
    static let maxWalkDepth = 6

    private static let readChunkSize = 262_144

    // Pre-allocated byte needles for fast line pre-filtering before JSON parsing.
    private static let claudeAssistantBytes = Data("\"assistant\"".utf8)
    private static let rateLimitBytes = Data("rate_limit".utf8)
    private static let usageLimitBytes = Data("usage_limit_reached".utf8)
    private static let apiErrorMsgBytes = Data("isApiErrorMessage".utf8)
    private static let agyPlannerBytes = Data("PLANNER_RESPONSE".utf8)
    private static let codexTokenCountBytes = Data("token_count".utf8)
    private static let codexSessionMetaBytes = Data("session_meta".utf8)
    private static let codexTurnContextBytes = Data("turn_context".utf8)
    private static let codexErrorBytes = Data("\"error\"".utf8)

    private struct FileEntry {
        let url: URL
        let mtime: TimeInterval
        let size: UInt64
    }

    private struct MutableWindow {
        var tokens = AgentTokenBreakdown()
        var requests: Int = 0
        var sessions = Set<String>()

        mutating func record(_ rec: AgentUsageRecord, sessionKey: String? = nil) {
            tokens.add(rec)
            requests += 1
            sessions.insert(sessionKey ?? rec.sessionId)
        }

        func finalized() -> AgentWindowStats {
            AgentWindowStats(tokens: tokens, requests: requests, sessions: sessions.count)
        }
    }

    static func scan(
        homeDir: URL = Scanner.home,
        orcaSupportDir: URL? = nil,
        codexHome: URL? = nil,
        now: Date = Date(),
        cache: inout AgentScanCache
    ) -> AgentUsageSnapshot {
        let resolvedOrcaDir = orcaSupportDir ?? homeDir.appendingPathComponent("Library/Application Support/orca", isDirectory: true)
        let resolvedCodexHome: URL = {
            if let codexHome { return codexHome }
            let realHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
            if homeDir.standardizedFileURL.path == realHome,
               let env = ProcessInfo.processInfo.environment["CODEX_HOME"], !env.isEmpty {
                return URL(fileURLWithPath: env, isDirectory: true)
            }
            return homeDir.appendingPathComponent(".codex", isDirectory: true)
        }()

        let nowSec = now.timeIntervalSince1970
        let fiveHoursAgo = now.addingTimeInterval(-fiveHoursSeconds)
        let todayStart = Calendar.current.startOfDay(for: now)
        let staleCutoffSec = now.addingTimeInterval(-staleFileSeconds).timeIntervalSince1970

        var seenPaths = Set<String>()
        var allRateLimits: [AgentRateLimitWarning] = []

        // 1. Claude Code
        let claudeProjectsDir = homeDir.appendingPathComponent(".claude/projects", isDirectory: true)
        let claudeSessionsDir = homeDir.appendingPathComponent(".claude/sessions", isDirectory: true)
        let claudeAvailable = isDirectory(claudeProjectsDir)
        let claudeFiles = claudeAvailable ? collectFiles(root: claudeProjectsDir, maxDepth: maxWalkDepth) { url in
            url.pathExtension == "jsonl"
        } : []
        let claudeActiveSessions = countActiveClaudeSessions(sessionsDir: claudeSessionsDir)

        var claudeByDedupe: [String: AgentUsageRecord] = [:]
        var latestClaudeSuccess: Date?

        for file in claudeFiles {
            seenPaths.insert(file.url.path)
            if file.mtime < staleCutoffSec { continue }
            let parsed = parseClaudeFile(file, now: now, cache: &cache)
            for rec in parsed.records {
                claudeByDedupe[rec.dedupeKey] = rec
                if latestClaudeSuccess == nil || rec.timestamp > latestClaudeSuccess! {
                    latestClaudeSuccess = rec.timestamp
                }
            }
            allRateLimits.append(contentsOf: parsed.rateLimits)
        }

        // 若没有明确的 resetsAt, 当出现后续成功请求时自动清除限流状态
        for i in allRateLimits.indices where allRateLimits[i].agent == .claude && allRateLimits[i].resetsAt == nil {
            let occurred = allRateLimits[i].occurredAt
            let within5h = now.timeIntervalSince(occurred) < fiveHoursSeconds
            let noNewerSuccess = latestClaudeSuccess.map { $0 <= occurred } ?? true
            allRateLimits[i].active = within5h && noNewerSuccess
        }

        // 2. Orca / Antigravity
        let agyOrcaDir = resolvedOrcaDir.appendingPathComponent("agy-sessions", isDirectory: true)
        let agyGeminiDir = homeDir.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        let quotaReadings = readOrcaQuotaReadings(orcaSupportDir: resolvedOrcaDir)
        let orcaStats = readOrcaStats(orcaSupportDir: resolvedOrcaDir)
        let agyAvailable = isDirectory(agyOrcaDir) || isDirectory(agyGeminiDir) || !quotaReadings.isEmpty || orcaStats != nil

        var agyFiles: [FileEntry] = []
        if isDirectory(agyOrcaDir) {
            agyFiles.append(contentsOf: collectFiles(root: agyOrcaDir, maxDepth: maxWalkDepth) { $0.lastPathComponent == "transcript.jsonl" })
        }
        if isDirectory(agyGeminiDir) {
            agyFiles.append(contentsOf: collectFiles(root: agyGeminiDir, maxDepth: maxWalkDepth) { $0.lastPathComponent == "transcript.jsonl" })
        }

        var agyRecords: [AgentUsageRecord] = []
        for file in agyFiles {
            seenPaths.insert(file.url.path)
            if file.mtime < staleCutoffSec { continue }
            let parsed = parseAntigravityTranscript(file, now: now, cache: &cache)
            agyRecords.append(contentsOf: parsed.records)
            allRateLimits.append(contentsOf: parsed.rateLimits)
        }

        // 3. Gemini CLI
        let geminiTmpDir = homeDir.appendingPathComponent(".gemini/tmp", isDirectory: true)
        let geminiSessionsDir = homeDir.appendingPathComponent(".gemini/sessions", isDirectory: true)
        var geminiFiles: [FileEntry] = []
        if isDirectory(geminiTmpDir) {
            geminiFiles.append(contentsOf: collectFiles(root: geminiTmpDir, maxDepth: maxWalkDepth) { url in
                url.pathExtension == "json" && url.path.contains("/chats/")
            })
        }
        if isDirectory(geminiSessionsDir) {
            geminiFiles.append(contentsOf: collectFiles(root: geminiSessionsDir, maxDepth: maxWalkDepth) { url in
                url.pathExtension == "json"
            })
        }
        let geminiAvailable = !geminiFiles.isEmpty
        var geminiRecords: [AgentUsageRecord] = []
        for file in geminiFiles {
            seenPaths.insert(file.url.path)
            if file.mtime < staleCutoffSec { continue }
            geminiRecords.append(contentsOf: parseGeminiChatFile(file, cache: &cache))
        }

        // 4. Codex CLI
        let codexCandidates = [
            resolvedCodexHome.appendingPathComponent("sessions", isDirectory: true),
            resolvedOrcaDir.appendingPathComponent("codex-runtime-home/home/sessions", isDirectory: true),
        ]
        var seenCodexDirs = Set<String>()
        var codexDirs: [URL] = []
        for dir in codexCandidates {
            let p = dir.standardizedFileURL.path
            if seenCodexDirs.insert(p).inserted, isDirectory(dir) {
                codexDirs.append(dir)
            }
        }
        let codexFiles = codexDirs.flatMap { dir in
            collectFiles(root: dir, maxDepth: maxWalkDepth) { $0.pathExtension == "jsonl" }
        }
        let codexAvailable = !codexFiles.isEmpty || !codexDirs.isEmpty
        var codexRecords: [AgentUsageRecord] = []
        for file in codexFiles {
            seenPaths.insert(file.url.path)
            if file.mtime < staleCutoffSec { continue }
            let parsed = parseCodexFile(file, now: now, cache: &cache)
            codexRecords.append(contentsOf: parsed.records)
            allRateLimits.append(contentsOf: parsed.rateLimits)
        }

        // 清理已经被删除文件的缓存条目
        if cache.count > seenPaths.count {
            cache = cache.filter { seenPaths.contains($0.key) }
        }

        // 聚合 5 小时与今日窗口
        var allRecords: [AgentUsageRecord] = []
        allRecords.reserveCapacity(claudeByDedupe.count + agyRecords.count + geminiRecords.count + codexRecords.count)
        allRecords.append(contentsOf: claudeByDedupe.values)
        allRecords.append(contentsOf: agyRecords)
        allRecords.append(contentsOf: geminiRecords)
        allRecords.append(contentsOf: codexRecords)

        var agentLast5h: [AgentKind: MutableWindow] = [:]
        var agentToday: [AgentKind: MutableWindow] = [:]
        var agentLastActivity: [AgentKind: Date] = [:]
        for kind in AgentKind.allCases {
            agentLast5h[kind] = MutableWindow()
            agentToday[kind] = MutableWindow()
        }

        struct ModelBucket {
            let key: String
            let agent: AgentKind
            let model: String
            var last5h = MutableWindow()
            var today = MutableWindow()
            var lastActivityAt: Date?
        }
        var modelBuckets: [String: ModelBucket] = [:]
        var totalLast5h = MutableWindow()
        var totalToday = MutableWindow()

        let futureGuard = Date(timeIntervalSince1970: nowSec + 60)
        for rec in allRecords {
            if rec.timestamp > futureGuard { continue }
            let in5h = rec.timestamp >= fiveHoursAgo
            let inToday = rec.timestamp >= todayStart
            if !in5h && !inToday { continue }

            if agentLastActivity[rec.agent].map({ rec.timestamp > $0 }) ?? true {
                agentLastActivity[rec.agent] = rec.timestamp
            }

            let mKey = "\(rec.agent.rawValue):\(rec.model)"
            var mBucket = modelBuckets[mKey] ?? ModelBucket(key: mKey, agent: rec.agent, model: rec.model)
            if mBucket.lastActivityAt.map({ rec.timestamp > $0 }) ?? true {
                mBucket.lastActivityAt = rec.timestamp
            }

            let scopedSession = "\(rec.agent.rawValue):\(rec.sessionId)"
            if in5h {
                agentLast5h[rec.agent]?.record(rec)
                mBucket.last5h.record(rec)
                totalLast5h.record(rec, sessionKey: scopedSession)
            }
            if inToday {
                agentToday[rec.agent]?.record(rec)
                mBucket.today.record(rec)
                totalToday.record(rec, sessionKey: scopedSession)
            }
            modelBuckets[mKey] = mBucket
        }

        let sortedRateLimits = Array(allRateLimits.sorted { $0.occurredAt > $1.occurredAt }.prefix(10))
        func latestActiveLimit(_ agent: AgentKind) -> AgentRateLimitWarning? {
            sortedRateLimits.first { $0.agent == agent && $0.active }
        }

        let agentEntries: [(AgentKind, Bool, Int)] = [
            (.claude, claudeAvailable, claudeFiles.count),
            (.antigravity, agyAvailable, agyFiles.count),
            (.gemini, geminiAvailable, geminiFiles.count),
            (.codex, codexAvailable, codexFiles.count),
        ]

        let agents: [AgentSourceSummary] = agentEntries.map { kind, available, filesCount in
            AgentSourceSummary(
                agent: kind,
                label: kind.displayName,
                available: available,
                last5h: agentLast5h[kind]?.finalized() ?? AgentWindowStats(),
                today: agentToday[kind]?.finalized() ?? AgentWindowStats(),
                totalSessionsSeen: filesCount,
                activeSessions: kind == .claude ? claudeActiveSessions : 0,
                lastActivityAt: agentLastActivity[kind],
                activeRateLimit: latestActiveLimit(kind)
            )
        }

        let models: [AgentModelUsage] = modelBuckets.values
            .map {
                AgentModelUsage(
                    agent: $0.agent,
                    agentLabel: $0.agent.displayName,
                    model: $0.model,
                    last5h: $0.last5h.finalized(),
                    today: $0.today.finalized(),
                    lastActivityAt: $0.lastActivityAt
                )
            }
            .sorted {
                if $0.last5h.tokens.allTotal != $1.last5h.tokens.allTotal {
                    return $0.last5h.tokens.allTotal > $1.last5h.tokens.allTotal
                }
                if $0.today.tokens.allTotal != $1.today.tokens.allTotal {
                    return $0.today.tokens.allTotal > $1.today.tokens.allTotal
                }
                return $0.model < $1.model
            }

        let hasDetected = agents.contains(where: \.available) || !quotaReadings.isEmpty || orcaStats != nil
        let totalSessionsSeen = agents.reduce(0) { $0 + $1.totalSessionsSeen }

        return AgentUsageSnapshot(
            scannedAt: now,
            hasDetectedAgents: hasDetected,
            last5h: totalLast5h.finalized(),
            today: totalToday.finalized(),
            totalSessionsSeen: totalSessionsSeen,
            activeSessions: claudeActiveSessions,
            agents: agents,
            models: models,
            rateLimits: sortedRateLimits,
            quotaReadings: quotaReadings,
            orcaStats: orcaStats
        )
    }

    // MARK: - 增量 JSONL 解析

    private static func parseClaudeFile(
        _ file: FileEntry,
        now: Date,
        cache: inout AgentScanCache
    ) -> (records: [AgentUsageRecord], rateLimits: [AgentRateLimitWarning]) {
        let path = file.url.path
        var state = prepareIncrementalState(path: path, file: file, cache: &cache)
        if state.mtime == file.mtime && state.fileSize == file.size && state.byteOffset >= file.size {
            // 仅刷新 resetsAt 是否仍在未来
            let limits = refreshedRateLimits(state.rateLimits, now: now)
            return (Array(state.recordsByKey.values), limits)
        }

        let fallbackSessionId = file.url.deletingPathExtension().lastPathComponent
        let fallbackDate = Date(timeIntervalSince1970: file.mtime)

        let readBytes = readIncrementalLines(path: path, startOffset: state.byteOffset, fileSize: file.size) { lineData in
            state.lineCount += 1
            guard lineData.range(of: claudeAssistantBytes) != nil
                || lineData.range(of: rateLimitBytes) != nil
                || lineData.range(of: usageLimitBytes) != nil
                || lineData.range(of: apiErrorMsgBytes) != nil
            else { return }

            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }
            let timestamp = toDate(obj["timestamp"]) ?? fallbackDate
            let sessionId = nonEmptyString(obj["sessionId"]) ?? fallbackSessionId
            let msg = obj["message"] as? [String: Any]
            let msgText = msg.map { extractTextContent($0["content"]) } ?? ""

            let isRateLimit = (obj["error"] as? String) == "rate_limit"
                || (obj["apiError"] as? String) == "usage_limit_reached"
                || (obj["apiErrorType"] as? String) == "rate_limit_error"
                || (((obj["isApiErrorMessage"] as? Bool) == true) && matchesRateLimitText(msgText))

            if isRateLimit {
                let apiParams = obj["apiErrorParams"] as? [String: Any]
                let rateLimitInfo = apiParams?["rate_limit_info"] as? [String: Any]
                let quotaLimits = obj["quotaLimits"] as? [String: Any]

                let resetsAt = toDate(rateLimitInfo?["resetsAt"])
                    ?? toDate(quotaLimits?["resetsAt"])
                    ?? parseResetTimeFromMessage(msgText, occurredAt: timestamp)
                let rateLimitType = nonEmptyString(rateLimitInfo?["rateLimitType"])
                    ?? nonEmptyString(quotaLimits?["rateLimitType"])
                let active = resetsAt.map { $0 > now } ?? (now.timeIntervalSince(timestamp) < fiveHoursSeconds)

                state.rateLimits.append(AgentRateLimitWarning(
                    agent: .claude,
                    agentLabel: AgentKind.claude.displayName,
                    active: active,
                    message: msgText.isEmpty ? "Claude Code rate limit reached" : msgText,
                    rateLimitType: rateLimitType,
                    occurredAt: timestamp,
                    resetsAt: resetsAt,
                    sourceFile: path
                ))
                return
            }

            guard (obj["type"] as? String) == "assistant", let msg else { return }
            guard let model = nonEmptyString(msg["model"]), model != "<synthetic>" else { return }
            guard let usage = msg["usage"] as? [String: Any] else { return }

            let input = toInt64(usage["input_tokens"])
            let output = toInt64(usage["output_tokens"])
            let cacheCreation = toInt64(usage["cache_creation_input_tokens"])
            let cacheRead = toInt64(usage["cache_read_input_tokens"])
            guard input + output + cacheCreation + cacheRead > 0 else { return }

            let dedupeKey = nonEmptyString(msg["id"])
                ?? nonEmptyString(obj["requestId"])
                ?? "\(path):\(state.lineCount)"

            state.recordsByKey[dedupeKey] = AgentUsageRecord(
                dedupeKey: dedupeKey,
                agent: .claude,
                model: model,
                sessionId: sessionId,
                timestamp: timestamp,
                input: input,
                output: output,
                cacheCreation: cacheCreation,
                cacheRead: cacheRead
            )
        }

        state.byteOffset += readBytes
        state.mtime = file.mtime
        state.fileSize = file.size
        cache[path] = state
        return (Array(state.recordsByKey.values), refreshedRateLimits(state.rateLimits, now: now))
    }

    private static func parseAntigravityTranscript(
        _ file: FileEntry,
        now: Date,
        cache: inout AgentScanCache
    ) -> (records: [AgentUsageRecord], rateLimits: [AgentRateLimitWarning]) {
        let path = file.url.path
        var state = prepareIncrementalState(path: path, file: file, cache: &cache)
        if state.mtime == file.mtime && state.fileSize == file.size && state.byteOffset >= file.size {
            return (Array(state.recordsByKey.values), refreshedRateLimits(state.rateLimits, now: now))
        }

        // 路径格式: .../brain/<conversation-id>/.system_generated/logs/transcript.jsonl
        let brainConvDir = file.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sessionId = brainConvDir.lastPathComponent.isEmpty ? path : brainConvDir.lastPathComponent
        let fallbackDate = Date(timeIntervalSince1970: file.mtime)

        let readBytes = readIncrementalLines(path: path, startOffset: state.byteOffset, fileSize: file.size) { lineData in
            state.lineCount += 1
            guard lineData.range(of: agyPlannerBytes) != nil || lineData.range(of: rateLimitBytes) != nil else { return }
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }
            guard (obj["type"] as? String) == "PLANNER_RESPONSE" else { return }
            guard let model = nonEmptyString(obj["model"]) else { return }

            let timestamp = toDate(obj["created_at"] ?? obj["timestamp"]) ?? fallbackDate
            let input = toInt64(obj["input_tokens"])
            let output = toInt64(obj["output_tokens"])
            let cacheRead = toInt64(obj["cache_read_tokens"])
            guard input + output + cacheRead > 0 else { return }

            let stepKey: String = {
                if let idx = obj["step_index"] as? Int { return "\(path):step:\(idx)" }
                if let idx = obj["step_index"] as? NSNumber { return "\(path):step:\(idx.intValue)" }
                return "\(path):line:\(state.lineCount)"
            }()

            state.recordsByKey[stepKey] = AgentUsageRecord(
                dedupeKey: stepKey,
                agent: .antigravity,
                model: model,
                sessionId: sessionId,
                timestamp: timestamp,
                input: input,
                output: output,
                cacheCreation: 0,
                cacheRead: cacheRead
            )

            if let status = obj["status"] as? String,
               status.range(of: #"rate_limit|quota"#, options: [.regularExpression, .caseInsensitive]) != nil,
               now.timeIntervalSince(timestamp) < fiveHoursSeconds {
                state.rateLimits.append(AgentRateLimitWarning(
                    agent: .antigravity,
                    agentLabel: AgentKind.antigravity.displayName,
                    active: true,
                    message: "Antigravity reported \(status)",
                    rateLimitType: nil,
                    occurredAt: timestamp,
                    resetsAt: nil,
                    sourceFile: path
                ))
            }
        }

        state.byteOffset += readBytes
        state.mtime = file.mtime
        state.fileSize = file.size
        cache[path] = state
        return (Array(state.recordsByKey.values), refreshedRateLimits(state.rateLimits, now: now))
    }

    private static func parseGeminiChatFile(_ file: FileEntry, cache: inout AgentScanCache) -> [AgentUsageRecord] {
        let path = file.url.path
        if let cached = cache[path], cached.mtime == file.mtime && cached.fileSize == file.size {
            return cached.orderedRecords
        }

        var records: [AgentUsageRecord] = []
        if let data = try? Data(contentsOf: file.url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let sessionId = nonEmptyString(root["sessionId"]) ?? file.url.deletingPathExtension().lastPathComponent
            let fallbackDate = toDate(root["lastUpdated"] ?? root["startTime"]) ?? Date(timeIntervalSince1970: file.mtime)
            let messages = root["messages"] as? [[String: Any]] ?? []

            for (idx, msg) in messages.enumerated() {
                guard let tokens = msg["tokens"] as? [String: Any] else { continue }
                let model = nonEmptyString(msg["model"]) ?? "gemini"
                let input = toInt64(tokens["input"])
                let output = toInt64(tokens["output"]) + toInt64(tokens["thoughts"])
                let cacheRead = toInt64(tokens["cached"])
                guard input + output + cacheRead > 0 else { continue }

                let msgId = nonEmptyString(msg["id"]) ?? "\(idx)"
                records.append(AgentUsageRecord(
                    dedupeKey: "\(path):\(msgId)",
                    agent: .gemini,
                    model: model,
                    sessionId: sessionId,
                    timestamp: toDate(msg["timestamp"]) ?? fallbackDate,
                    input: input,
                    output: output,
                    cacheCreation: 0,
                    cacheRead: cacheRead
                ))
            }
        }

        var state = AgentCachedFileState()
        state.mtime = file.mtime
        state.fileSize = file.size
        state.byteOffset = file.size
        state.orderedRecords = records
        cache[path] = state
        return records
    }

    private static func parseCodexFile(
        _ file: FileEntry,
        now: Date,
        cache: inout AgentScanCache
    ) -> (records: [AgentUsageRecord], rateLimits: [AgentRateLimitWarning]) {
        let path = file.url.path
        var state = prepareIncrementalState(path: path, file: file, cache: &cache)
        if state.codexSessionId.isEmpty {
            state.codexSessionId = file.url.deletingPathExtension().lastPathComponent
        }
        if state.mtime == file.mtime && state.fileSize == file.size && state.byteOffset >= file.size {
            return (state.orderedRecords, refreshedRateLimits(state.rateLimits, now: now))
        }

        let fallbackDate = Date(timeIntervalSince1970: file.mtime)
        let readBytes = readIncrementalLines(path: path, startOffset: state.byteOffset, fileSize: file.size) { lineData in
            state.lineCount += 1
            guard lineData.range(of: codexTokenCountBytes) != nil
                || lineData.range(of: codexSessionMetaBytes) != nil
                || lineData.range(of: codexTurnContextBytes) != nil
                || lineData.range(of: rateLimitBytes) != nil
                || lineData.range(of: codexErrorBytes) != nil
            else { return }

            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }
            let timestamp = toDate(obj["timestamp"]) ?? fallbackDate
            let payload = obj["payload"] as? [String: Any]
            let type = obj["type"] as? String

            if type == "session_meta", let sid = nonEmptyString(payload?["id"]) {
                state.codexSessionId = sid
                return
            }
            if type == "turn_context", let model = nonEmptyString(payload?["model"]) {
                state.codexCurrentModel = model
                return
            }

            if type == "event_msg", let payload, (payload["type"] as? String) == "token_count" {
                let info = payload["info"] as? [String: Any]
                let lastUsage = info?["last_token_usage"] as? [String: Any]
                let totalUsage = info?["total_token_usage"] as? [String: Any]

                var input: Int64 = 0
                var cacheRead: Int64 = 0
                var output: Int64 = 0

                if let lastUsage {
                    input = toInt64(lastUsage["input_tokens"])
                    cacheRead = toInt64(lastUsage["cached_input_tokens"])
                    output = toInt64(lastUsage["output_tokens"]) + toInt64(lastUsage["reasoning_output_tokens"])
                } else if let totalUsage {
                    let tIn = toInt64(totalUsage["input_tokens"])
                    let tCached = toInt64(totalUsage["cached_input_tokens"])
                    let tOut = toInt64(totalUsage["output_tokens"]) + toInt64(totalUsage["reasoning_output_tokens"])
                    input = max(0, tIn - state.codexPrevInput)
                    cacheRead = max(0, tCached - state.codexPrevCached)
                    output = max(0, tOut - state.codexPrevOutput)
                    state.codexPrevInput = tIn
                    state.codexPrevCached = tCached
                    state.codexPrevOutput = tOut
                }

                let model = nonEmptyString(info?["model"]) ?? state.codexCurrentModel
                if input + cacheRead + output > 0 {
                    state.orderedRecords.append(AgentUsageRecord(
                        dedupeKey: "\(path):\(state.lineCount)",
                        agent: .codex,
                        model: model,
                        sessionId: state.codexSessionId,
                        timestamp: timestamp,
                        input: input,
                        output: output,
                        cacheCreation: 0,
                        cacheRead: cacheRead
                    ))
                }
                return
            }

            if let payload,
               let pType = payload["type"] as? String,
               pType == "error" || pType == "rate_limit",
               let message = payload["message"] as? String,
               matchesRateLimitText(message) {
                let resetsAt = toDate(payload["resets_at"] ?? payload["resetsAt"])
                let active = resetsAt.map { $0 > now } ?? (now.timeIntervalSince(timestamp) < fiveHoursSeconds)
                state.rateLimits.append(AgentRateLimitWarning(
                    agent: .codex,
                    agentLabel: AgentKind.codex.displayName,
                    active: active,
                    message: message,
                    rateLimitType: nil,
                    occurredAt: timestamp,
                    resetsAt: resetsAt,
                    sourceFile: path
                ))
            }
        }

        state.byteOffset += readBytes
        state.mtime = file.mtime
        state.fileSize = file.size
        cache[path] = state
        return (state.orderedRecords, refreshedRateLimits(state.rateLimits, now: now))
    }

    // MARK: - 增量读取核心

    private static func prepareIncrementalState(path: String, file: FileEntry, cache: inout AgentScanCache) -> AgentCachedFileState {
        if let existing = cache[path], file.size >= existing.byteOffset {
            return existing
        }
        // 文件被截断或重建, 从头重新解析
        return AgentCachedFileState()
    }

    /// 从 startOffset 开始分块读取, 按换行切分并仅在确认行完整时推进消费字节数
    private static func readIncrementalLines(
        path: String,
        startOffset: UInt64,
        fileSize: UInt64,
        handleLine: (Data) -> Void
    ) -> UInt64 {
        guard fileSize > startOffset, let fh = FileHandle(forReadingAtPath: path) else { return 0 }
        defer { try? fh.close() }

        do {
            try fh.seek(toOffset: startOffset)
        } catch {
            return 0
        }

        var buffer = Data()
        var consumedBytes: UInt64 = 0
        let newline = UInt8(ascii: "\n")
        let cr = UInt8(ascii: "\r")

        while true {
            let chunk: Data
            do {
                chunk = try fh.read(upToCount: readChunkSize) ?? Data()
            } catch {
                break
            }
            if chunk.isEmpty { break }
            buffer.append(chunk)

            autoreleasepool {
                var lineStart = buffer.startIndex
                while let nlIndex = buffer[lineStart...].firstIndex(of: newline) {
                    var lineEnd = nlIndex
                    if lineEnd > lineStart && buffer[buffer.index(before: lineEnd)] == cr {
                        lineEnd = buffer.index(before: lineEnd)
                    }
                    if lineEnd > lineStart {
                        handleLine(buffer[lineStart..<lineEnd])
                    }
                    let next = buffer.index(after: nlIndex)
                    consumedBytes += UInt64(buffer.distance(from: lineStart, to: next))
                    lineStart = next
                }
                if lineStart > buffer.startIndex {
                    buffer.removeSubrange(buffer.startIndex..<lineStart)
                }
            }
        }

        // 文件末尾没有换行符: 若它是完整的 JSON 行则消费, 若是不完整的半行则留到下次写入补全
        if !buffer.isEmpty {
            var trimmed = buffer
            if trimmed.last == cr { trimmed.removeLast() }
            if !trimmed.isEmpty, (try? JSONSerialization.jsonObject(with: trimmed)) != nil {
                handleLine(trimmed)
                consumedBytes += UInt64(buffer.count)
            }
        }

        return consumedBytes
    }

    private static func refreshedRateLimits(_ list: [AgentRateLimitWarning], now: Date) -> [AgentRateLimitWarning] {
        list.map { item in
            var copy = item
            if let resetsAt = item.resetsAt {
                copy.active = resetsAt > now
            } else {
                copy.active = now.timeIntervalSince(item.occurredAt) < fiveHoursSeconds
            }
            return copy
        }
    }

    // MARK: - Orca 配额与统计文件

    private static func formatQuotaLabel(_ seriesKey: String) -> String {
        switch seriesKey {
        case "local|claude|default|session": return "Claude 5h Session"
        case "local|claude|default|weekly": return "Claude Weekly"
        case "local|antigravity|default|gemini-5h": return "Antigravity Gemini 5h"
        case "local|antigravity|default|gemini-weekly": return "Antigravity Gemini Weekly"
        default:
            let parts = seriesKey.split(separator: "|").map(String.init).filter { !$0.isEmpty && $0 != "local" && $0 != "default" }
            return parts.isEmpty ? seriesKey : parts.joined(separator: " · ")
        }
    }

    private static func readOrcaQuotaReadings(orcaSupportDir: URL) -> [AgentQuotaReading] {
        let file = orcaSupportDir.appendingPathComponent("orca-usage-readings.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let series = root["series"] as? [String: Any] else { return [] }

        var readings: [AgentQuotaReading] = []
        for (key, value) in series {
            guard let entry = value as? [String: Any],
                  let points = entry["points"] as? [[Any]],
                  let last = points.last,
                  last.count >= 2,
                  let recordedAt = toDate(last[0]),
                  let usedPercent = toDouble(last[1]) else { continue }
            let resetsAt = last.count >= 3 ? toDate(last[2]) : nil
            let windowMinutes = Int(toInt64(entry["windowMinutes"]))
            readings.append(AgentQuotaReading(
                key: key,
                label: formatQuotaLabel(key),
                usedPercent: usedPercent,
                windowMinutes: windowMinutes,
                recordedAt: recordedAt,
                resetsAt: resetsAt
            ))
        }
        return readings.sorted { $0.recordedAt > $1.recordedAt }
    }

    private static func readOrcaStats(orcaSupportDir: URL) -> AgentOrcaStats? {
        let file = orcaSupportDir.appendingPathComponent("orca-stats.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let aggregates = root["aggregates"] as? [String: Any] else { return nil }
        return AgentOrcaStats(
            totalAgentsSpawned: Int(toInt64(aggregates["totalAgentsSpawned"])),
            totalAgentTimeMs: toInt64(aggregates["totalAgentTimeMs"])
        )
    }

    // MARK: - 活跃会话与文件遍历

    private static func countActiveClaudeSessions(sessionsDir: URL) -> Int {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: sessionsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var count = 0
        for url in entries where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pidNum = obj["pid"] as? NSNumber else { continue }
            let pid = pidNum.int32Value
            if pid > 0 && isPidAlive(pid) {
                count += 1
            }
        }
        return count
    }

    private static func isPidAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func collectFiles(root: URL, maxDepth: Int, predicate: (URL) -> Bool) -> [FileEntry] {
        let fm = FileManager.default
        var results: [FileEntry] = []
        var stack: [(url: URL, depth: Int)] = [(root, 0)]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]

        while let current = stack.popLast() {
            guard current.depth <= maxDepth,
                  let children = try? fm.contentsOfDirectory(at: current.url, includingPropertiesForKeys: keys, options: []) else {
                continue
            }
            for child in children {
                guard let rv = try? child.resourceValues(forKeys: Set(keys)) else { continue }
                if rv.isDirectory == true {
                    stack.append((child, current.depth + 1))
                } else if rv.isRegularFile == true, predicate(child) {
                    let mtime = rv.contentModificationDate?.timeIntervalSince1970 ?? 0
                    let size = UInt64(max(0, rv.fileSize ?? 0))
                    results.append(FileEntry(url: child, mtime: mtime, size: size))
                }
            }
        }
        return results
    }

    // MARK: - 字段解析与时间工具

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func toInt64(_ value: Any?) -> Int64 {
        if let i = value as? Int64 { return max(0, i) }
        if let i = value as? Int { return max(0, Int64(i)) }
        if let d = value as? Double, d.isFinite { return max(0, Int64(d)) }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? max(0, Int64(d)) : 0
        }
        return 0
    }

    private static func toDouble(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private static func extractTextContent(_ content: Any?) -> String {
        if let str = content as? String { return str }
        guard let array = content as? [[String: Any]] else { return "" }
        return array.compactMap { $0["text"] as? String }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchesRateLimitText(_ text: String) -> Bool {
        text.range(of: #"hit your .*limit|rate[- ]?limit|usage limit"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func toDate(_ value: Any?) -> Date? {
        if let d = value as? Date { return d }
        if let num = toDouble(value), num > 0 {
            let sec = num < 1_000_000_000_000 ? num : (num / 1000.0)
            return Date(timeIntervalSince1970: sec)
        }
        if let raw = value as? String {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            if let d = isoFractional.date(from: s) { return d }
            if let d = isoStandard.date(from: s) { return d }
        }
        return nil
    }

    /// 从类似 "You've hit your 5-hour limit · resets 8:00pm" 的提示里提取重置时间
    static func parseResetTimeFromMessage(_ message: String, occurredAt: Date, calendar: Calendar = .current) -> Date? {
        guard let regex = try? NSRegularExpression(
            pattern: #"resets\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#,
            options: [.caseInsensitive]
        ) else { return nil }

        let ns = message as NSString
        guard let match = regex.firstMatch(in: message, range: NSRange(location: 0, length: ns.length)) else { return nil }

        guard var hour = Int(ns.substring(with: match.range(at: 1))) else { return nil }
        let minute: Int = match.range(at: 2).location != NSNotFound ? (Int(ns.substring(with: match.range(at: 2))) ?? 0) : 0
        let ampm: String? = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)).lowercased() : nil

        if let ampm {
            if ampm == "pm" && hour < 12 { hour += 12 }
            if ampm == "am" && hour == 12 { hour = 0 }
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }

        var comps = calendar.dateComponents([.year, .month, .day], from: occurredAt)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        guard var candidate = calendar.date(from: comps) else { return nil }
        if candidate <= occurredAt {
            candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate.addingTimeInterval(86400)
        }
        return candidate
    }
}

@MainActor
final class AgentUsageMonitor: ObservableObject {
    static let shared = AgentUsageMonitor()
    static let settingKey = "menuBarAgentUsage"

    @Published private(set) var snapshot: AgentUsageSnapshot = .empty
    @Published private(set) var isScanning = false

    private var timer: Timer?
    private nonisolated(unsafe) var scanCache: AgentScanCache = [:]
    private let workerQueue = DispatchQueue(label: "com.toolula.cleaner.agent-usage", qos: .utility)

    /// 后台时停掉
    func stop() {
        timer?.invalidate(); timer = nil
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                AgentUsageMonitor.shared.refresh()
            }
        }
    }

    func refresh() {
        if Demo.on {
            snapshot = Demo.agentUsageSnapshot()
            return
        }
        guard !isScanning else { return }
        isScanning = true
        let home = Scanner.home
        workerQueue.async { [weak self] in
            guard let self else { return }
            var localCache = self.scanCache
            let snap = AgentUsageScanner.scan(homeDir: home, cache: &localCache)
            self.scanCache = localCache
            DispatchQueue.main.async {
                self.snapshot = snap
                self.isScanning = false
            }
        }
    }
}
