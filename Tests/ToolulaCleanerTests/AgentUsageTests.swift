import Foundation
import XCTest
@testable import ToolulaCleaner

final class AgentUsageTests: FakeHomeTestCase {
    private func jsonLine(_ obj: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    func testAutoHideWhenNoAgentDirectoriesExist() {
        var cache: AgentScanCache = [:]
        let snap = AgentUsageScanner.scan(
            homeDir: home,
            orcaSupportDir: home.appendingPathComponent("Library/Application Support/orca"),
            codexHome: home.appendingPathComponent(".codex"),
            now: Date(),
            cache: &cache
        )

        XCTAssertFalse(snap.hasDetectedAgents)
        XCTAssertTrue(snap.agents.allSatisfy { !$0.available })
        XCTAssertEqual(snap.last5h.tokens.allTotal, 0)
        XCTAssertEqual(snap.today.tokens.allTotal, 0)
        XCTAssertTrue(snap.models.isEmpty)
        XCTAssertTrue(snap.activeRateLimits.isEmpty)

        // 无本地日志目录时菜单栏卡片自动隐藏; --demo 模式仍显示; 设置关闭时不显示
        XCTAssertFalse(MenuBarFormatter.shouldShowAgentCard(settingEnabled: true, snapshot: snap, isDemo: false))
        XCTAssertTrue(MenuBarFormatter.shouldShowAgentCard(settingEnabled: true, snapshot: snap, isDemo: true))
        XCTAssertFalse(MenuBarFormatter.shouldShowAgentCard(settingEnabled: false, snapshot: Demo.agentUsageSnapshot(), isDemo: true))
    }

    func testClaudeDeduplication5hVsTodayAndRateLimitExtraction() throws {
        // 固定在当天下午 18:00, 确保 8 小时前仍属于同一天 (10:00), 1 小时前属于 5h 窗口 (17:00)
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 18
        comps.minute = 0
        comps.second = 0
        let now = try XCTUnwrap(Calendar.current.date(from: comps))
        let within5h = now.addingTimeInterval(-60 * 60)
        let earlierToday = now.addingTimeInterval(-8 * 60 * 60)
        let yesterday = now.addingTimeInterval(-30 * 60 * 60)
        let resetsAtSec = Int(now.addingTimeInterval(90 * 60).timeIntervalSince1970)

        let claudeProj = home.appendingPathComponent(".claude/projects/-proj-a", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let logFile = claudeProj.appendingPathComponent("sess-1.jsonl")

        let lines = try [
            // 昨天: 5h 和今天都不算
            jsonLine([
                "type": "assistant",
                "timestamp": isoString(yesterday),
                "sessionId": "sess-1",
                "message": [
                    "id": "msg_old",
                    "model": "claude-opus-4-6",
                    "usage": ["input_tokens": 999, "output_tokens": 999, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0],
                ],
            ]),
            // 今早 (8h 前): 只计入今天, 不计入近 5 小时
            jsonLine([
                "type": "assistant",
                "timestamp": isoString(earlierToday),
                "sessionId": "sess-1",
                "message": [
                    "id": "msg_morning",
                    "model": "claude-sonnet-4-6",
                    "usage": ["input_tokens": 100, "output_tokens": 50, "cache_creation_input_tokens": 20, "cache_read_input_tokens": 300],
                ],
            ]),
            // 近 5 小时内重复的 message.id: 只算一次
            jsonLine([
                "type": "assistant",
                "timestamp": isoString(within5h),
                "sessionId": "sess-1",
                "requestId": "req_1",
                "message": [
                    "id": "msg_dup",
                    "model": "claude-opus-4-6",
                    "usage": ["input_tokens": 10, "output_tokens": 200, "cache_creation_input_tokens": 500, "cache_read_input_tokens": 4000],
                ],
            ]),
            jsonLine([
                "type": "assistant",
                "timestamp": isoString(within5h),
                "sessionId": "sess-1",
                "requestId": "req_1",
                "message": [
                    "id": "msg_dup",
                    "model": "claude-opus-4-6",
                    "usage": ["input_tokens": 10, "output_tokens": 200, "cache_creation_input_tokens": 500, "cache_read_input_tokens": 4000],
                ],
            ]),
            // 5 小时限流记录 (带 <synthetic> 模型应被模型列表排除)
            jsonLine([
                "type": "assistant",
                "timestamp": isoString(now.addingTimeInterval(-5 * 60)),
                "sessionId": "sess-1",
                "error": "rate_limit",
                "isApiErrorMessage": true,
                "apiErrorParams": [
                    "rate_limit_info": ["rateLimitType": "five_hour", "resetsAt": resetsAtSec],
                ],
                "message": [
                    "id": "msg_syn",
                    "model": "<synthetic>",
                    "usage": ["input_tokens": 0, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0],
                    "content": [["type": "text", "text": "You've hit your 5-hour limit · resets 7:30pm"]],
                ],
            ]),
        ]

        try (lines.joined(separator: "\n") + "\n").write(to: logFile, atomically: true, encoding: .utf8)

        var cache: AgentScanCache = [:]
        let snap = AgentUsageScanner.scan(homeDir: home, now: now, cache: &cache)

        XCTAssertTrue(snap.hasDetectedAgents)
        XCTAssertTrue(MenuBarFormatter.shouldShowAgentCard(settingEnabled: true, snapshot: snap, isDemo: false))

        let claude = try XCTUnwrap(snap.agents.first { $0.agent == .claude })
        XCTAssertTrue(claude.available)
        XCTAssertEqual(claude.last5h.requests, 1)
        XCTAssertEqual(claude.last5h.tokens.input, 10)
        XCTAssertEqual(claude.last5h.tokens.output, 200)
        XCTAssertEqual(claude.last5h.tokens.cacheCreation, 500)
        XCTAssertEqual(claude.last5h.tokens.cacheRead, 4000)
        XCTAssertEqual(claude.last5h.tokens.allTotal, 4710)

        XCTAssertEqual(claude.today.requests, 2)
        XCTAssertEqual(claude.today.tokens.directTotal, 150 + 210)
        XCTAssertEqual(claude.today.tokens.allTotal, 470 + 4710)

        let limit = try XCTUnwrap(claude.activeRateLimit)
        XCTAssertTrue(limit.active)
        XCTAssertEqual(limit.rateLimitType, "five_hour")
        XCTAssertEqual(Int(try XCTUnwrap(limit.resetsAt).timeIntervalSince1970), resetsAtSec)
        XCTAssertEqual(AgentUsageFormatter.countdown(until: limit.resetsAt, occurredAt: limit.occurredAt, now: now), "1h 30m")

        XCTAssertFalse(snap.models.contains { $0.model == "<synthetic>" })
    }

    func testIncrementalParsingReadsOnlyAppendedBytes() throws {
        let now = Date()
        let recent = now.addingTimeInterval(-10 * 60)
        let claudeProj = home.appendingPathComponent(".claude/projects/-proj-inc", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let logFile = claudeProj.appendingPathComponent("inc.jsonl")

        let firstLine = try jsonLine([
            "type": "assistant",
            "timestamp": isoString(recent),
            "sessionId": "inc-1",
            "message": [
                "id": "m1",
                "model": "claude-opus-4-6",
                "usage": ["input_tokens": 100, "output_tokens": 50, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 200],
            ],
        ]) + "\n"
        try firstLine.write(to: logFile, atomically: true, encoding: .utf8)

        var cache: AgentScanCache = [:]
        let snap1 = AgentUsageScanner.scan(homeDir: home, now: now, cache: &cache)
        XCTAssertEqual(snap1.last5h.tokens.allTotal, 350)
        let firstOffset = try XCTUnwrap(cache[logFile.path]?.byteOffset)
        XCTAssertEqual(firstOffset, UInt64(firstLine.utf8.count))

        // 追加第二行 (新字节写入同一文件)
        let secondLine = try jsonLine([
            "type": "assistant",
            "timestamp": isoString(now.addingTimeInterval(-2 * 60)),
            "sessionId": "inc-1",
            "message": [
                "id": "m2",
                "model": "claude-opus-4-6",
                "usage": ["input_tokens": 40, "output_tokens": 60, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 900],
            ],
        ]) + "\n"
        let fh = try FileHandle(forWritingTo: logFile)
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(secondLine.utf8))
        try fh.close()
        // 确保 mtime 有变化以触发增量读取
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(1)], ofItemAtPath: logFile.path)

        let snap2 = AgentUsageScanner.scan(homeDir: home, now: now.addingTimeInterval(1), cache: &cache)
        XCTAssertEqual(snap2.last5h.requests, 2)
        XCTAssertEqual(snap2.last5h.tokens.allTotal, 350 + 1000)
        let secondOffset = try XCTUnwrap(cache[logFile.path]?.byteOffset)
        XCTAssertEqual(secondOffset, UInt64(firstLine.utf8.count + secondLine.utf8.count))
    }

    func testSkipsStaleFilesOlderThan48Hours() throws {
        let now = Date()
        let claudeProj = home.appendingPathComponent(".claude/projects/-proj-stale", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let staleFile = claudeProj.appendingPathComponent("old.jsonl")

        let line = try jsonLine([
            "type": "assistant",
            "timestamp": isoString(now.addingTimeInterval(-60 * 60)),
            "sessionId": "old",
            "message": [
                "id": "m_stale",
                "model": "claude-opus-4-6",
                "usage": ["input_tokens": 500, "output_tokens": 500],
            ],
        ]) + "\n"
        try line.write(to: staleFile, atomically: true, encoding: .utf8)
        let staleMtime = now.addingTimeInterval(-60 * 3600)
        try fm.setAttributes([.modificationDate: staleMtime], ofItemAtPath: staleFile.path)

        var cache: AgentScanCache = [:]
        let snap = AgentUsageScanner.scan(homeDir: home, now: now, cache: &cache)

        XCTAssertTrue(snap.hasDetectedAgents)
        XCTAssertNil(cache[staleFile.path], "超过 48 小时的旧日志在初始扫描时应跳过解析")
        XCTAssertEqual(snap.last5h.tokens.allTotal, 0)
    }

    func testRateLimitTextResetFallbackAndMultiAgentLogs() throws {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 16
        comps.minute = 0
        comps.second = 0
        let now = try XCTUnwrap(Calendar.current.date(from: comps))
        let recent = now.addingTimeInterval(-20 * 60)

        // 1. 文本里的 resets 8:00pm 解析
        let parsedReset = try XCTUnwrap(AgentUsageScanner.parseResetTimeFromMessage(
            "You've hit your 5-hour limit · resets 8:00pm",
            occurredAt: now
        ))
        XCTAssertEqual(Calendar.current.component(.hour, from: parsedReset), 20)
        XCTAssertEqual(Calendar.current.component(.minute, from: parsedReset), 0)
        XCTAssertEqual(AgentUsageFormatter.countdown(until: parsedReset, occurredAt: now, now: now), "4h")

        // 2. Orca / Antigravity transcript + quota readings + stats
        let orcaDir = home.appendingPathComponent("Library/Application Support/orca", isDirectory: true)
        let agyLogDir = orcaDir.appendingPathComponent("agy-sessions/acct-1/brain/conv-1/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogDir, withIntermediateDirectories: true)
        try (jsonLine([
            "type": "PLANNER_RESPONSE",
            "step_index": 1,
            "status": "DONE",
            "created_at": isoString(recent),
            "model": "gemini-4-hydrogen-high",
            "input_tokens": 1200,
            "cache_read_tokens": 300,
            "output_tokens": 250,
        ]) + "\n").write(to: agyLogDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let quotaObj: [String: Any] = [
            "version": 1,
            "series": [
                "local|claude|default|session": [
                    "windowMinutes": 300,
                    "points": [[Int(now.timeIntervalSince1970) - 60, 72, Int(now.timeIntervalSince1970) + 3600]],
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: quotaObj).write(to: orcaDir.appendingPathComponent("orca-usage-readings.json"))
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "aggregates": ["totalAgentsSpawned": 5, "totalAgentTimeMs": 90_000],
        ]).write(to: orcaDir.appendingPathComponent("orca-stats.json"))

        // 3. Gemini CLI chat log
        let geminiChats = home.appendingPathComponent(".gemini/tmp/proj/chats", isDirectory: true)
        try fm.createDirectory(at: geminiChats, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: [
            "sessionId": "gem-1",
            "messages": [[
                "id": "m1",
                "timestamp": isoString(recent),
                "model": "gemini-3-pro",
                "tokens": ["input": 400, "output": 120, "thoughts": 30, "cached": 100],
            ]],
        ]).write(to: geminiChats.appendingPathComponent("session-1.json"))

        // 4. Codex CLI session log
        let codexDir = home.appendingPathComponent(".codex/sessions/2026/12/15", isDirectory: true)
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let codexLines = try [
            jsonLine(["type": "session_meta", "timestamp": isoString(recent), "payload": ["id": "codex-1"]]),
            jsonLine(["type": "turn_context", "timestamp": isoString(recent), "payload": ["model": "gpt-5-codex"]]),
            jsonLine([
                "type": "event_msg",
                "timestamp": isoString(recent),
                "payload": [
                    "type": "token_count",
                    "info": [
                        "last_token_usage": [
                            "input_tokens": 500,
                            "cached_input_tokens": 200,
                            "output_tokens": 100,
                            "reasoning_output_tokens": 50,
                        ],
                    ],
                ],
            ]),
        ]
        try (codexLines.joined(separator: "\n") + "\n").write(to: codexDir.appendingPathComponent("rollout-1.jsonl"), atomically: true, encoding: .utf8)

        var cache: AgentScanCache = [:]
        let snap = AgentUsageScanner.scan(homeDir: home, now: now, cache: &cache)

        XCTAssertEqual(snap.agents.first { $0.agent == .antigravity }?.last5h.tokens.allTotal, 1750)
        XCTAssertEqual(snap.agents.first { $0.agent == .gemini }?.last5h.tokens.allTotal, 650)
        XCTAssertEqual(snap.agents.first { $0.agent == .codex }?.last5h.tokens.allTotal, 850)
        XCTAssertEqual(snap.last5h.tokens.allTotal, 1750 + 650 + 850)
        XCTAssertEqual(snap.quotaReadings.first?.usedPercent, 72)
        XCTAssertEqual(snap.orcaStats?.totalAgentsSpawned, 5)

        XCTAssertEqual(AgentUsageFormatter.compactTokens(950), "950")
        XCTAssertEqual(AgentUsageFormatter.compactTokens(1_500), "1.5K")
        XCTAssertEqual(AgentUsageFormatter.compactTokens(24_000), "24K")
        XCTAssertEqual(AgentUsageFormatter.compactTokens(4_620_000), "4.62M")
        XCTAssertEqual(AgentUsageFormatter.compactTokens(18_880_000), "18.9M")

        let demoSnap = Demo.agentUsageSnapshot(at: now)
        XCTAssertTrue(demoSnap.hasDetectedAgents)
        XCTAssertEqual(MenuBarFormatter.topAgentRows(from: demoSnap).count, 3)
        XCTAssertEqual(demoSnap.activeRateLimits.count, 1)
    }
}
