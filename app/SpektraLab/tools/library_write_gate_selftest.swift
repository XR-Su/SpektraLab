import Foundation

@main
struct LibraryWriteGateSelfTest {
    static func main() {
        let gate = LibraryWriteGate()
        let old = gate.issue()
        let current = gate.issue()
        var output = ""
        precondition(!gate.run(old) { output = "old" }, "a superseded deferred write must not run")
        precondition(gate.run(current) { output = "new" }, "the current write runs")
        precondition(output == "new", "the newer snapshot remains on disk")
        let later = gate.issue()
        precondition(!gate.run(current) { output = "old again" }, "an old snapshot remains invalid")
        precondition(gate.run(later) { output = "later" } && output == "later", "later saves still work")
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let inFlight = gate.issue()
        DispatchQueue.global().async {
            gate.run(inFlight) { started.signal(); release.wait(); output = "in flight" }
            done.signal()
        }
        started.wait()
        DispatchQueue.global().async {
            let newer = gate.issue()
            gate.run(newer) { output = "after in-flight write" }
            done.signal()
        }
        release.signal()
        done.wait(); done.wait()
        precondition(output == "after in-flight write", "a new save follows an in-flight older write")
        print("library write ordering checks passed")
    }
}
