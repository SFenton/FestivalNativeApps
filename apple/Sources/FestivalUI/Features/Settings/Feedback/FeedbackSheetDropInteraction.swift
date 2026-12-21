#if os(iOS)
import Foundation
import UIKit

/// Routes media drops from a sheet and its child controls without changing ordinary text drops.
@MainActor
final class FeedbackMediaDropCoordinator: NSObject, UIDropInteractionDelegate, UITextDropDelegate {
    var accepts: () -> Bool
    var onTargetChange: (Bool) -> Void
    var onDrop: ([NSItemProvider]) -> Void
    var prepareSession: (() -> Void)?
    private var targets = 0

    init(accepts: @escaping () -> Bool, onTargetChange: @escaping (Bool) -> Void, onDrop: @escaping ([NSItemProvider]) -> Void) {
        self.accepts = accepts
        self.onTargetChange = onTargetChange
        self.onDrop = onDrop
    }

    /// Whether a drop contains an image or movie the form recognizes.
    static func holdsMedia(_ session: any UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: FeedbackPickedMedia.droppableTypes.map(\.identifier))
    }

    /// A drop copies media to the form and is forbidden while the form sends.
    var operation: UIDropOperation { accepts() ? .copy : .forbidden }

    /// Keep the highlight while any of the overlapping targets contains the drag.
    func entered() {
        targets += 1
        if targets == 1 { onTargetChange(true) }
    }

    /// Clear the highlight after leaving the last target.
    func exited() {
        guard targets > 0 else { return }
        targets -= 1
        if targets == 0 { onTargetChange(false) }
    }

    /// Clear the highlight whether or not a drag was dropped.
    func ended() {
        guard targets > 0 else { return }
        targets = 0
        onTargetChange(false)
    }

    /// Attach recognized items from the session.
    func perform(_ session: any UIDropSession) {
        ended()
        guard accepts() else { return }
        onDrop(session.items.map(\.itemProvider))
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        prepareSession?()
        return Self.holdsMedia(session)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) { entered() }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: operation)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) { exited() }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) { ended() }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) { perform(session) }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, proposalForDrop drop: any UITextDropRequest) -> UITextDropProposal {
        guard Self.holdsMedia(drop.dropSession) else { return drop.suggestedProposal }
        let proposal = UITextDropProposal(operation: operation)
        proposal.dropPerformer = .delegate
        proposal.dropProgressMode = .custom
        return proposal
    }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, willPerformDrop drop: any UITextDropRequest) {
        if Self.holdsMedia(drop.dropSession) { perform(drop.dropSession) }
    }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, dropSessionDidEnter session: any UIDropSession) {
        if Self.holdsMedia(session) { entered() }
    }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, dropSessionDidExit session: any UIDropSession) {
        if Self.holdsMedia(session) { exited() }
    }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, dropSessionDidEnd session: any UIDropSession) {
        if Self.holdsMedia(session) { ended() }
    }
}
#endif
