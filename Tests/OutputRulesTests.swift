import CoreAudio

func outputRulesTests() {
    check(OutputRules.isSameDevice(uid: "AA-BB-CC-DD-EE-0F:output", address: "aa-bb-cc-dd-ee-0f"), "Bluetooth device matches its audio output")
    check(!OutputRules.isSameDevice(uid: "AA-BB-CC-DD-EE-0F:output", address: "aa-bb-cc-dd-ee-10"), "different device doesn't match")
    check(!OutputRules.isSameDevice(uid: "BuiltInSpeakerDevice", address: ""), "empty address never matches")
    check(OutputRules.icon(transport: kAudioDeviceTransportTypeBuiltIn, name: "MacBook Air Speakers") == "laptopcomputer", "Mac speakers icon")
    check(OutputRules.icon(transport: kAudioDeviceTransportTypeBluetooth, name: "My AirPods Pro") == "airpodspro", "AirPods Pro icon")
    check(OutputRules.battery(single: 0, left: 80, right: 60) == 60, "lower earbud shown")
    check(OutputRules.battery(single: 55, left: 0, right: 0) == 55, "single battery shown")
    check(OutputRules.battery(single: 0, left: 0, right: 0) == nil, "no battery reported")
}
