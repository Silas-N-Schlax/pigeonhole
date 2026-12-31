import Foundation

/// Tidying up the branch once its PR is done.
extension DiffSession {
    var branchAction: HeadBranch.Action? {
        guard let details, details.state != .open else { return nil }
        return details.headBranch?.action
    }

    func changeBranch() async -> Bool {
        guard !isBusy, let action = branchAction, let id = details?.id, let branch = details?.headBranch else { return false }
        let worked = await send {
            switch action {
            case .delete: try await $0.delete(branch)
            case .restore: try await $0.restore(branch)
            }
        }
        guard worked else { return false }
        // GitHub's own answer can lag a moment behind.
        if details?.id == id { details?.headBranch?.tip = action == .delete ? nil : branch.commit }
        show(action == .delete ? "Deleted \(branch.name)" : "Restored \(branch.name)")
        return true
    }
}
