import AppKit

extension WindowPlacement {
    // Only interpret a verified width-only resize as a minimum. Position,
    // height, timeout and identity failures still use normal recovery.
    func snap(from start: CGRect, into pair: WindowPair, accommodate: (WindowPair) throws -> Void) throws -> CGRect {
        var current = start
        if start.width > pair.goal.width {
            var probe = start
            probe.size.width = pair.goal.width
            var accepted = false
            let resize = WindowPlacement(read: read, validate: validate, write: { adjustment in
                try write(adjustment)
                accepted = true
            }, refused: refused)
            do {
                current = try resize.apply(from: start, to: probe)
            } catch let partial as PartialResize {
                current = partial.frame
            } catch WindowActionFailure.refused {
                guard accepted else { throw WindowActionFailure.refused }
                try validate(.beforeWrite)
                current = try read()
                guard WindowScreens.same(current, start) else { throw WindowActionFailure.changed }
            }
        }
        var adjustingPartner = false
        do {
            let width = max(pair.goal.width, current.width)
            guard let adjusted = pair.fitting(width: width) else { throw WindowActionFailure.noRoom }
            current = try apply(from: current, to: adjusted.goal)
            if adjusted.goal != pair.goal {
                adjustingPartner = true
                try accommodate(adjusted)
            }
            return current
        } catch {
            if !adjustingPartner, let failure = error as? WindowActionFailure, failure == .unsafe || failure == .busy { throw error }
            if let partial = error as? PartialResize { current = partial.frame }
            if current != start {
                do { _ = try apply(from: current, to: start) }
                catch { throw WindowActionFailure.unsafe }
            }
            if error is PartialResize { throw WindowActionFailure.refused }
            throw error
        }
    }

    // Resize only the captured partner. If it too reaches a minimum, restore
    // its previous split before returning control to the chosen window.
    func makeRoom(from start: CGRect, for goal: CGRect) throws {
        do {
            _ = try apply(from: start, to: goal)
        } catch let partial as PartialResize {
            do { _ = try apply(from: partial.frame, to: start) }
            catch { throw WindowActionFailure.unsafe }
            throw WindowActionFailure.noRoom
        } catch WindowActionFailure.refused {
            throw WindowActionFailure.noRoom
        }
    }
}
