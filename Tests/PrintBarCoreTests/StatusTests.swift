import Foundation
import Testing
@testable import PrintBarCore

func merged(_ r: inout PrinterReport, _ json: String) -> Bool { r.merge(message: Data(json.utf8)) }

func report(_ json: String) -> PrinterReport {
    var r = PrinterReport()
    r.merge(message: Data(json.utf8))
    return r
}

@Suite struct StatusTests {
    @Test func partialUpdatesKeepEarlierValues() {
        var r = report(#"{"print":{"command":"push_status","gcode_state":"RUNNING","mc_percent":40,"mc_remaining_time":74,"layer_num":10,"total_layer_num":240,"subtask_name":"bracket","nozzle_temper":219.8,"nozzle_target_temper":220,"bed_temper":55,"bed_target_temper":55,"stg_cur":0}}"#)
        let accepted = merged(&r, #"{"print":{"command":"push_status","msg":1,"mc_percent":41}}"#)
        #expect(accepted)
        #expect(r.percent == 41)
        #expect(r.layer == 10 && r.totalLayers == 240)
        #expect(r.jobName == "bracket")
        #expect(r.remainingMinutes == 74)
        #expect(r.nozzles == [Temperature(current: 220, target: 220)])
        #expect(r.state == .printing && r.operation == "Printing")
    }

    @Test func nestedPartialUpdatesMergeDeeply() {
        var r = report(#"{"print":{"command":"push_status","device":{"bed":{"info":{"temp":3604535}},"x":{"y":1}}}}"#)
        r.merge(message: Data(#"{"print":{"command":"push_status","device":{"x":{"y":2}}}}"#.utf8))
        #expect(r.bed == Temperature(current: 55, target: 55))
    }

    @Test func ignoresCommandEchoesAndGarbage() {
        var r = PrinterReport()
        for junk in [#"{"print":{"command":"gcode_line","mc_percent":99}}"#, "nope", "[1]", ""] {
            let accepted = merged(&r, junk)
            #expect(!accepted)
        }
        #expect(r.percent == nil && r.state == .unknown)
    }

    @Test func dualNozzlesUsePackedTemperatures() {
        let r = report(#"{"print":{"command":"push_status","nozzle_temper":1,"device":{"extruder":{"info":[{"id":1,"temp":5767327},{"id":0,"temp":14418140}]}}}}"#)
        #expect(r.nozzles == [Temperature(current: 220, target: 220), Temperature(current: 159, target: 88)])
    }

    @Test(arguments: [
        (#""gcode_state":"RUNNING","stg_cur":4"#, "Changing filament", PrintState.printing),
        (#""gcode_state":"RUNNING","stg_cur":"2""#, "Heating bed", .printing),
        (#""gcode_state":"RUNNING","stg_cur":255"#, "Printing", .printing),
        (#""gcode_state":"RUNNING","stg_cur":999"#, "Working (step 999)", .printing),
        (#""gcode_state":"PREPARE","stg_cur":-1,"gcode_file_prepare_percent":"30""#, "Downloading print file, 30%", .preparing),
        (#""gcode_state":"PREPARE","stg_cur":1,"gcode_file_prepare_percent":"100""#, "Leveling bed", .preparing),
        (#""gcode_state":"PAUSE","stg_cur":6"#, "Filament ran out", .paused),
        (#""gcode_state":"PAUSE","stg_cur":0"#, "Waiting for you to resume", .paused),
        (#""gcode_state":"FINISH","stg_cur":0"#, "Print finished", .finished),
        (#""gcode_state":"FAILED","stg_cur":0"#, "Print failed", .failed),
        (#""gcode_state":"IDLE","stg_cur":0"#, "Ready", .idle),
        (#""gcode_state":"IDLE","stg_cur":24"#, "Loading filament", .idle),
        (#""gcode_state":"NEWSTATE""#, "Status not recognized", .unknown),
    ])
    func operations(fields: String, text: String, state: PrintState) {
        let r = report("{\"print\":{\"command\":\"push_status\",\(fields)}}")
        #expect(r.operation == text)
        #expect(r.state == state)
    }

    @Test func userCancelIsNotAFailureEvenAfterTheErrorClears() {
        var r = report(#"{"print":{"command":"push_status","gcode_state":"FAILED","print_error":50348044}}"#)
        #expect(r.state == .cancelled && r.alert == nil)
        r.merge(message: Data(#"{"print":{"command":"push_status","print_error":0}}"#.utf8))
        #expect(r.state == .cancelled)
        r.merge(message: Data(#"{"print":{"command":"push_status","gcode_state":"RUNNING"}}"#.utf8))
        r.merge(message: Data(#"{"print":{"command":"push_status","gcode_state":"FAILED"}}"#.utf8))
        #expect(r.state == .failed)
    }

    @Test func alertsShowCodes() {
        #expect(report(#"{"print":{"command":"push_status","print_error":134184967}}"#).alert == "Printer error 07FF-8007")
        #expect(report(#"{"print":{"command":"push_status","hms":[{"attr":50335744,"code":131073}]}}"#).alert == "Printer warning 0300-1000-0002-0001")
        // Routine first-layer notice and low-severity messages are not alerts.
        #expect(report(#"{"print":{"command":"push_status","hms":[{"attr":201327360,"code":196619}]}}"#).alert == nil)
    }

    @Test func durations() {
        #expect(shortDuration(minutes: 74) == "1h 14m")
        #expect(shortDuration(minutes: 9) == "9m")
        #expect(shortDuration(minutes: 0) == "<1m")
        #expect(shortDuration(minutes: 1500) == "1d 1h")
    }
}
