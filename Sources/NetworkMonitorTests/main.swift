import Foundation
import Security

// Run with: make test (Scripts/test.sh, which runs a copy a build meanwhile
// doesn't replace, #739)
//
// Exits non-zero on any failure, so this works as a pre-commit or CI gate.

// A line at a time, so a crash comes right after the last test that finished.
// Into a pipe, as on CI, output went out 16 KB at a time, and a crash lost the
// rest: two crashes in the Accessibility tests were read as UpdateWatch's and
// UpdaterScan's (#488, #406).
setvbuf(stdout, nil, _IOLBF, 0)

// Never a password dialog (#739): what would ask fails its test instead.
SecKeychainSetUserInteractionAllowed(false)

// Not a test: what came in, for Scripts/incoming-vm.sh (#955).
if let index = CommandLine.arguments.firstIndex(of: "--incoming-probe") {
    let seconds = CommandLine.arguments.dropFirst(index + 1).first.flatMap(Double.init) ?? 20
    runIncomingProbe(seconds: seconds)
    exit(0)
}

print("NetworkMonitor test suite")
print(String(repeating: "─", count: 62))

runByteFormatTests()
runMenuBarTitleTests()
runMenuBarColorsTests()
runAppPlacementTests()
runMenuBarPartsTests()
runPowerProfileTests()
runSpeedRefreshTests()
runLoginItemTests()
runGatewayProbeTests()
runNettopParserTests()
runSampleSummaryTests()
runTunnelCreditTests()
runTrafficScopeTests()
runServerDirectoryTests()
runConnectionsTests()
runDirectionTests()
runIncomingTests()
runListBehaviourTests()
runWorldMapTests()
runFilterTests()
runHandshakeNameTests()
runSetupTests()
runPermissionNoticeTests()
runFirewallTests()
runPageRulesTests()
runAddressRulesTests()
runSiteCertificatesTests()
runPageRewriterTests()
runEnhancedBlockingTests()
runBrowserExtensionTests()
runEnhancedProxyTests()
runEnhancedSwitchTests()
runEnhancedSecurityTests()
runSecureBridgeTests()
runAppCopiesTests()
runSiteRuleTests()
runBlocklistTests()
runBlockEverythingTests()
runAdRuleTests()
runListLibraryTests()
runDNSAliasTests()
runAskSiteTests()
runNetworkRuleTests()
runRuleExportTests()
runSignatureRuleTests()
runGeoDataTests()
runHelperDaemonTests()
runNettopStreamIntegrationTests()
runNettopFailureTests()
runInterfaceClassificationTests()
runInterfaceDeltaTrackerTests()
runRateSmootherTests()
runAppIdentityTests()
runUsageStoreTests()
runUsageHistoryTests()
runDataTodayTests()
runBackgroundDownloadsTests()
runPopoverPeriodTests()
runSettingsTests()
runFeatureTests()
runUsageRowPartitionTests()
runLiveOrderTests()
runLiveSpeedTests()
runInternetAddressTests()
runPopoverMetricsTests()
runNetworkFingerprintTests()
runMeteredHeuristicTests()
runConnectionStatusTests()
runDataLimitTests()
runMobileDataTests()
runSuppressionJournalTests()
runPreferenceSuppressorTests()
runConfigFileSuppressorTests()
runMeteringControllerTests()
runLowDataModeParsingTests()
runInterfaceFlagOwnershipTests()
runLowDataModeSuppressorTests()
runLowDataModeMeteringTests()
runHelperInstallerTests()
runUpdaterScanTests()
runUpdateWatchTests()
runUpdateFolderSuppressorTests()
runHostsFileTests()
runJSONConfigEditTests()
runSuppressedValueTests()
runSpeedTestTests()
runMenuBarStripTests()
runPopoverAnchorTests()
runWindowStackTests()
runWiFiNamesTests()
runLocalizationTests()
runDocsLinkTests()
runAccessibilityTests()
runUpdateTests()
runKeyboardTests()
runPopoverHeightTests()
runPopoverScrollTests()
runPopoverStillTests()
runPopoverActivationTests()
runPauseAdsTests()
runRulesTests()
runAssetCheckTests()

// Last: every test's own settings, gone, files and all (#557).
Check.suite("Settings the tests made (#557)") {
    Check.test("none is left in ~/Library/Preferences") {
        let left = Check.removeDefaults()
        Check.expectTrue(left.isEmpty, "still there: \(left.prefix(5))")
    }
}

exit(Check.summarize())
