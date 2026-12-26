import SwiftUI
import TawnyKit

/// Up, score, down: one shape in three panes. The vote fills its pane; the same arrow again takes it back.
struct VotePanes: View {
    let post: Post
    var outer = Outer.top
    var height: CGFloat = 52
    @ObservedObject private var marks = Marks.shared
    @State private var showsParts = false
    @State private var nudge = 0
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        let vote = marks.vote(post), score = marks.score(post)
        HStack(spacing: 2) {
            arrow(1, vote).pane(outer.intersection(.left), vote == 1 ? Color.up : .pane)
            Button { withAnimation(.easeOut(duration: 0.15)) { showsParts.toggle() } } label: {
                VStack(spacing: 5) {
                    if showsParts {
                        VStack(alignment: .leading, spacing: 0) {
                            Label("\(ups)", systemImage: "arrowtriangle.up.fill").foregroundStyle(Color.up)
                            Label("\(downs)", systemImage: "arrowtriangle.down.fill").foregroundStyle(Color.down)
                        }
                        .font(.footnote.weight(.semibold).monospacedDigit()).imageScale(.small)
                    } else {
                        Text("\(score)").font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(vote > 0 ? Color(hex: 0xA5E8AE) : vote < 0 ? Color(hex: 0xFFB9B1) : .words)
                            .contentTransition(.numericText(value: Double(score))).lineLimit(1).minimumScaleFactor(0.6)
                        share
                    }
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .pane([])
            }
            .buttonStyle(.safe)
            .accessibilityLabel("Score \(score), \(ups) up, \(downs) down")
            .accessibilityIdentifier("action.Score")
            arrow(-1, vote).pane(outer.intersection(.right), vote == -1 ? Color.down : .pane)
        }
        .animation(.easeOut(duration: 0.2), value: vote)
        .task(id: showsParts) {
            guard showsParts else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.15)) { showsParts = false } }
        }
    }

    private var ups: Int { max(0, post.up + (marks.vote(post) == 1 ? 1 : 0) - (post.vote == 1 ? 1 : 0)) }
    private var downs: Int { max(0, abs(post.down) + (marks.vote(post) == -1 ? 1 : 0) - (post.vote == -1 ? 1 : 0)) }

    /// How many of all votes went up.
    private var share: some View {
        let part = ups + downs > 0 ? CGFloat(ups) / CGFloat(ups + downs) : 0.5
        return HStack(spacing: 1) {
            Capsule().fill(ups + downs > 0 ? Color.up : .white.opacity(0.2)).frame(width: 45 * part)
            Capsule().fill(ups + downs > 0 ? Color.down : .white.opacity(0.2))
        }
        .frame(width: 46, height: 4)
        .clipShape(Capsule())
    }

    private func arrow(_ value: Int, _ vote: Int) -> some View {
        let on = vote == value, up = value == 1
        return Button {
            nudge += value
            marks.vote(value, post)
        } label: {
            Image(systemName: (up ? "arrowshape.up" : "arrowshape.down") + (on ? ".fill" : "")).font(.system(size: 24, weight: .semibold))
                .foregroundStyle(on ? (up ? Color.upInk : .downInk) : up ? .up : .down)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: isCalm ? 0 : up ? max(0, nudge) : min(0, nudge)) { view, y in view.offset(y: y) } keyframes: { _ in
                    SpringKeyframe(up ? -5 : 5, duration: 0.1)
                    SpringKeyframe(0, duration: 0.2)
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.safe)
        .accessibilityLabel(up ? "Vote up" : "Vote down")
        .accessibilityIdentifier(up ? "action.Vote up" : "action.Vote down")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
