import AppKit
import FerroCaptureKit
import SwiftUI

struct BlockedPermissionContext: Equatable, Sendable {
    let actionTitle: String
    let operation: CaptureOperationKind
    let decision: PermissionGateDecision
}

struct MacPermissionsSheetView: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        VStack(spacing: 0) {
            MacPermissionsPanelContent(
                model: model,
                blockedContext: model.blockedPermissionContext,
                showDismissButton: true
            )
            .padding(22)
        }
        .frame(width: 680)
        .frame(minHeight: 540)
        .background(theme.canvas)
    }
}

struct MacPermissionsPanelContent: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    let blockedContext: BlockedPermissionContext?
    let showDismissButton: Bool

    var body: some View {
        let missingRequired = blockedContext?.decision.missingRequired ?? (model.isScreenRecordingGranted ? [] : [.screenRecording])
        let showMicFallback: Bool = {
            guard let ctx = blockedContext else { return false }
            return ctx.operation == .videoRecord(includeMic: true)
                && model.isScreenRecordingGranted
                && ctx.decision.missingRequired == [.microphone]
        }()

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(blockedContext != nil ? "Permissions Required" : "macOS Privacy & Security")
                        .ferroHeading(15)
                        .foregroundStyle(theme.textPrimary)
                    Text("Capture & recording stay locked until required permissions are granted.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(theme.noteLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                FerroStatusLabel(
                    text: model.permissionsSummary,
                    color: model.isScreenRecordingGranted ? theme.success : theme.warning
                )
                if showDismissButton {
                    FerroActionButton(title: "Done", height: 26, horizontalPadding: 12) {
                        model.dismissPermissionsSheet()
                    }
                }
            }

            // Blocked action explanation banner (only when triggered by a gated operation)
            if let ctx = blockedContext {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill")
                        .font(theme.iconFont(12, weight: .semibold))
                        .foregroundStyle(theme.warning)
                    Text(ctx.decision.message)
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if showMicFallback {
                        FerroActionButton(title: "Record Without Mic", height: 26, horizontalPadding: 10) {
                            model.startRecordingWithoutMicrophone()
                        }
                    }
                }
                .padding(.horizontal, theme.spaceMd)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.warningSoft))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.warning, lineWidth: theme.borderWidth))
            }

            // Full-chip Drag-and-Drop Setup Card
            VStack(alignment: .leading, spacing: 10) {
                DraggableAppBundleChip(
                    appURL: model.draggableAppBundleURL,
                    theme: theme,
                    onDragStarted: {
                        model.markScreenRecordingSetupInteracted()
                    },
                    onDragEnded: {
                        model.schedulePermissionRefreshBurst()
                    }
                )
                .frame(height: 64)

                HStack(spacing: theme.spaceSm) {
                    if !model.isScreenRecordingGranted && !model.showRelaunchPrompt {
                        FerroActionButton(title: "Open Screen Recording", height: 28, isPrimary: true) {
                            model.openMacPermissionSettings(.screenRecording)
                        }
                        FerroActionButton(title: "Reset Entry", height: 28) {
                            model.resetStaleMacPermission(.screenRecording)
                        }
                        FerroActionButton(title: "Reveal in Finder", height: 28) {
                            model.revealAppBundleInFinder()
                        }
                        if model.draggableAppBundleURL != nil {
                            FerroActionButton(title: "Relaunch", height: 28) {
                                model.relaunchAppBundle()
                            }
                        }
                        Spacer(minLength: 0)
                    } else if !model.isScreenRecordingGranted && model.showRelaunchPrompt {
                        FerroActionButton(title: "Relaunch FerroCapture", height: 28, isPrimary: true) {
                            model.relaunchAppBundle()
                        }
                        .ferroDisabled(model.draggableAppBundleURL == nil)
                        FerroActionButton(title: "Open Screen Recording", height: 28) {
                            model.openMacPermissionSettings(.screenRecording)
                        }
                        FerroActionButton(title: "Reset Entry", height: 28) {
                            model.resetStaleMacPermission(.screenRecording)
                        }
                        FerroActionButton(title: "Reveal in Finder", height: 28) {
                            model.revealAppBundleInFinder()
                        }
                        Spacer(minLength: 0)
                    } else {
                        FerroStatusLabel(
                            text: missingRequired.isEmpty ? "Permissions ready" : "Grant \(missingRequired.map(\.title).joined(separator: ", ")) below",
                            color: missingRequired.isEmpty ? theme.success : theme.warning
                        )
                        Spacer()
                        FerroActionButton(title: "Reveal in Finder", height: 28) {
                            model.revealAppBundleInFinder()
                        }
                        if showDismissButton && missingRequired.isEmpty {
                            FerroActionButton(title: "Continue", height: 28, isPrimary: true) {
                                model.dismissPermissionsSheet()
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            // All 5 macOS Permissions List
            VStack(spacing: 0) {
                ForEach(model.macPermissions) { perm in
                    permissionRow(perm)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            // Code-Signing Stability Footer
            HStack(spacing: 10) {
                Image(systemName: model.codeSigningInfo.isTccStableAcrossRebuilds ? "checkmark.seal" : "exclamationmark.shield")
                    .font(theme.iconFont(12))
                    .foregroundStyle(model.codeSigningInfo.isTccStableAcrossRebuilds ? theme.success : theme.textMuted)
                Text(
                    model.codeSigningInfo.kind == .adHoc && !model.isScreenRecordingGranted
                        ? "Ad-hoc dev build · if toggled On in System Settings, click Reset Entry, re-enable, then Relaunch."
                        : model.codeSigningInfo.summary
                )
                    .font(theme.sansFont(11.5))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                FerroActionButton(title: "Refresh", height: 26, horizontalPadding: 10) {
                    model.refreshMacPermissions()
                }
            }
            .padding(.horizontal, 2)
        }
        .onAppear {
            model.refreshMacPermissions()
            model.refreshCodeSigningInfo()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshMacPermissions()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if Task.isCancelled { break }
                model.refreshMacPermissions()
            }
        }
    }

    private func permissionRow(_ perm: MacPermissionStatus) -> some View {
        let badgeText: String = {
            switch perm.state {
            case .granted: return "Granted"
            case .denied, .restricted: return "Denied"
            case .notDetermined: return perm.isRequired ? "Required" : "Optional"
            }
        }()
        let badgeColor: Color = {
            switch perm.state {
            case .granted: return theme.success
            case .denied, .restricted: return theme.warning
            case .notDetermined: return perm.isRequired ? theme.warning : theme.textMuted
            }
        }()

        return HStack(spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 2) {
                Text(perm.title)
                    .font(theme.labelFont(12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(perm.purpose)
                    .font(theme.sansFont(11))
                    .foregroundStyle(theme.textMuted)
                    .ferroOneLine()
            }
            Spacer(minLength: 8)
            FerroStatusLabel(text: badgeText, color: badgeColor)
                .frame(width: 82, alignment: .trailing)

            HStack(spacing: 6) {
                if perm.kind == .accessibility && perm.state != .granted {
                    FerroActionButton(title: "Prompt", height: 24, horizontalPadding: 9) {
                        model.requestMacPermission(.accessibility)
                    }
                    FerroActionButton(title: "Open Settings", height: 24, horizontalPadding: 10) {
                        model.openMacPermissionSettings(.accessibility)
                    }
                } else if perm.state == .notDetermined && !perm.supportsDragAndDrop {
                    FerroActionButton(title: "Grant Access", height: 24, horizontalPadding: 10) {
                        model.requestMacPermission(perm.kind)
                    }
                } else {
                    FerroActionButton(title: "Open Settings", height: 24, horizontalPadding: 10) {
                        model.openMacPermissionSettings(perm.kind)
                    }
                }
            }
            .frame(minWidth: 112, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            if perm.kind != MacPermissionKind.allCases.first {
                Rectangle().fill(theme.borderRow).frame(height: 1)
            }
        }
    }
}
