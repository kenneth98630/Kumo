import SwiftUI
import UIKit

struct DebugDiagnosticsView: View {
    let diagnostics: DiagnosticsSnapshot
    let tokens: ThemeTokens
    let onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copiedToast: Bool = false

    var body: some View {
        ZStack {
            tokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Text("真機診斷與除錯")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textPrimary)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(tokens.controlSurface))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 14) {
                        // System & App Group Status
                        diagCard(title: "App Group 與 SQLite 索引") {
                            diagRow(label: "Bundle ID", value: diagnostics.bundleIdentifier.isEmpty ? "-" : diagnostics.bundleIdentifier)
                            diagRow(
                                label: "Profile App Groups",
                                value: diagnostics.provisionedAppGroups.isEmpty ? "無（免費自簽可能未含）" : diagnostics.provisionedAppGroups.joined(separator: ", "),
                                valueColor: diagnostics.provisionedAppGroups.isEmpty ? tokens.statusWarning : tokens.textPrimary
                            )
                            diagRow(label: "最終選定 Group ID", value: diagnostics.resolvedAppGroupID)
                            diagRow(
                                label: "containerURL 掛載",
                                value: diagnostics.appGroupAccessible ? "OK（正常互通）" : "NIL（獨立沙盒）",
                                valueColor: diagnostics.appGroupAccessible ? tokens.statusCatchable : tokens.statusMissed
                            )
                            diagRow(label: "已存目的地數量", value: "\(diagnostics.savedDestinationCount) 個")
                            diagRow(label: "最後寫入來源", value: diagnostics.appGroupLastWriteBy)
                            diagRow(label: "SQLite 站點總數", value: "\(diagnostics.sqliteStopCount)")
                            diagRow(label: "SQLite 路線總數", value: "\(diagnostics.sqliteRouteCount)")
                            diagRow(label: "索引版本", value: diagnostics.indexVersion)
                            diagRow(label: "SQLite 來源", value: BusIndexStore.shared.activeDatabaseSourceDescription)
                            if let code = AppGroupStore.shared.generateSyncCode() {
                                let hashPrefix = String(WidgetSyncCode.sha256Hex(code).prefix(8))
                                diagRow(label: "KUMO1 配置碼", value: "\(code.count) 字元 · #\(hashPrefix)")
                            }
                            diagRow(label: "定位授權狀態", value: DiagnosticsSnapshot.locationAuthDescription)
                        }

                        // GPS Diagnostics
                        diagCard(title: "最新 GPS 定位狀態") {
                            if let lat = diagnostics.lastLatitude, let lng = diagnostics.lastLongitude {
                                diagRow(label: "座標", value: String(format: "%.5f, %.5f", lat, lng))
                                diagRow(
                                    label: "水平精度",
                                    value: diagnostics.lastAccuracyMeters.map { String(format: "±%.0f m", $0) } ?? "-"
                                )
                                diagRow(
                                    label: "定位耗時",
                                    value: diagnostics.lastLocationLatencyMs.map { "\($0) ms" } ?? "-"
                                )
                                diagRow(
                                    label: "快取座標降級",
                                    value: diagnostics.usedCachedFallback ? "是（逾時降級）" : "否（即時定位）",
                                    valueColor: diagnostics.usedCachedFallback ? tokens.statusWarning : tokens.statusCatchable
                                )
                            } else {
                                Text("尚未取得定位紀錄")
                                    .font(.system(.caption, design: .rounded))
                                    .foregroundStyle(tokens.textMuted)
                            }
                        }

                        // Recent 10 API Calls
                        diagCard(title: "最近 10 次九巴 / 城巴 API 請求") {
                            if diagnostics.recentAPICalls.isEmpty {
                                Text("尚無請求紀錄")
                                    .font(.system(.caption, design: .rounded))
                                    .foregroundStyle(tokens.textMuted)
                            } else {
                                ForEach(diagnostics.recentAPICalls.prefix(10)) { call in
                                    HStack(spacing: 8) {
                                        Text(call.busOperator)
                                            .font(.system(.caption2, design: .rounded, weight: .bold))
                                            .foregroundStyle(tokens.textPrimary)
                                            .frame(width: 42, alignment: .leading)
                                        Text("\(call.routeNo) @ \(call.stopID)")
                                            .font(.system(.caption2, design: .rounded, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                        Spacer()
                                        Text("HTTP \(call.statusCode)")
                                            .font(.system(.caption2, design: .rounded, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(call.statusCode == 200 ? tokens.statusCatchable : tokens.statusMissed)
                                        Text("\(call.latencyMs)ms")
                                            .font(.system(.caption2, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.textMuted)
                                            .frame(width: 48, alignment: .trailing)
                                    }
                                }
                            }
                        }

                        // Copy Report Action
                        Button {
                            UIPasteboard.general.string = diagnostics.formattedTextReport()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            copiedToast = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                copiedToast = false
                            }
                        } label: {
                            Label(copiedToast ? "已複製診斷日誌！" : "一鍵複製診斷日誌", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            }
        }
        .onAppear { onRefresh() }
    }

    private func diagCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(tokens.textMuted)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .fill(tokens.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .strokeBorder(tokens.border, lineWidth: 1)
        )
    }

    private func diagRow(label: String, value: String, valueColor: Color? = nil) -> some View {
        HStack {
            Text(label)
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(tokens.textSecondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor ?? tokens.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
