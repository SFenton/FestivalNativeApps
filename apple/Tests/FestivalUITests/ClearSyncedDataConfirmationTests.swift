import Testing
@testable import FestivalUI

@Test func clearSyncedDataConfirmationUsesExactDestructiveCopy() {
    #expect(ClearSyncedDataConfirmation.title == "Clear Album Art?")
    #expect(ClearSyncedDataConfirmation.cancelLabel == "Cancel")
    #expect(ClearSyncedDataConfirmation.confirmLabel == "Clear")
    #expect(ClearSyncedDataConfirmation.cancelID == "fst.settings.sync.clear.cancel")
    #expect(ClearSyncedDataConfirmation.confirmID == "fst.settings.sync.clear.confirm")
    #expect(ClearSyncedDataConfirmation.message(syncEnabled: true) ==
        "This will clear your album art from your local device and trigger a re-sync. "
            + "Are you sure you want to continue?")
    #expect(ClearSyncedDataConfirmation.message(syncEnabled: false) ==
        "This will clear your album art from your local device. "
            + "Are you sure you want to continue?")
    #expect(ClearAllSyncedDataConfirmation.title == "Clear All Synced Data?")
    #expect(ClearAllSyncedDataConfirmation.cancelID ==
        "fst.settings.sync.clear-all.cancel")
    #expect(ClearAllSyncedDataConfirmation.confirmID ==
        "fst.settings.sync.clear-all.confirm")
    #expect(ClearAllSyncedDataConfirmation.message(syncEnabled: true) ==
        "This will clear your song list, album art, and synced offline data from your local device and re-sync enabled items. "
            + "Are you sure you want to continue?")
    #expect(ClearAllSyncedDataConfirmation.message(syncEnabled: false) ==
        "This will clear your song list, album art, and synced offline data from your local device and re-sync your song list and enabled offline data. "
            + "Are you sure you want to continue?")
}
