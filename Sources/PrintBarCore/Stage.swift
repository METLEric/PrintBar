/// The printer's current step (`stg_cur`), in plain words. Nil for "just printing" and "idle".
struct Stage {
    let text: String

    init?(_ id: Int) {
        // 0 is ordinary printing; X1 reports -1 and P1/A1 report 255 when there is no step.
        guard id > 0, id != 255 else { return nil }
        text = Self.names[id] ?? "Working (step \(id))"
    }

    private static let names: [Int: String] = [
        1: "Leveling bed", 2: "Heating bed", 3: "Calibrating vibration", 4: "Changing filament",
        5: "Paused by the print file", 6: "Filament ran out", 7: "Heating nozzle",
        8: "Calibrating extrusion", 9: "Scanning bed surface", 10: "Inspecting first layer",
        11: "Identifying build plate", 12: "Calibrating lidar", 13: "Homing toolhead",
        14: "Cleaning nozzle", 15: "Checking nozzle temperature", 16: "Paused by you",
        17: "Front cover came off", 18: "Calibrating lidar", 19: "Calibrating filament flow",
        20: "Nozzle temperature problem", 21: "Bed temperature problem", 22: "Unloading filament",
        23: "Skipped step detected", 24: "Loading filament", 25: "Calibrating motor noise",
        26: "AMS disconnected", 27: "Nozzle fan too slow", 28: "Chamber temperature problem",
        29: "Cooling chamber", 30: "Paused by the print file", 31: "Motor noise demo",
        32: "Filament stuck on nozzle", 33: "Filament cutter problem", 34: "First layer problem",
        35: "Nozzle clogged", 36: "Checking accuracy", 37: "Calibrating accuracy",
        38: "Checking accuracy", 39: "Calibrating nozzle offset", 40: "Leveling hot bed",
        41: "Checking quick release", 42: "Checking door and cover", 43: "Calibrating laser",
        44: "Checking platform", 45: "Checking camera position", 46: "Calibrating camera",
        47: "Leveling bed, phase 1", 48: "Leveling bed, phase 2", 49: "Heating chamber",
        50: "Cooling bed", 51: "Printing calibration lines", 52: "Checking material",
        53: "Calibrating live camera", 54: "Waiting for bed temperature",
        55: "Checking material position", 56: "Calibrating cutter", 57: "Measuring surface",
        58: "Preheating", 59: "Homing blade holder", 60: "Calibrating camera offset",
        61: "Calibrating blade holder", 62: "Testing nozzle change",
        63: "Waiting for chamber temperature", 64: "Preparing nozzle",
        65: "Calibrating clump detection", 66: "Purifying chamber air",
        67: "Measuring rotary attachment", 68: "Moving to purge chute", 69: "Cooling nozzle",
        70: "Centering toolhead", 71: "Fitting arcs", 72: "Detecting nozzle type",
        73: "Checking plate alignment", 74: "Checking bed for objects",
        75: "Checking under bed for objects", 76: "Priming nozzle", 77: "Preparing AMS",
        82: "Stabilizing bed temperature",
    ]
}
