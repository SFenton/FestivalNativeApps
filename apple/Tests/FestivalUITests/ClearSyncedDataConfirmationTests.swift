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
}
