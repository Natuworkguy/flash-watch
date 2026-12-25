import Foundation

// Run against the same route policy used by Headphones and Ear.
precondition(HeadphoneRoute.kind(name: "Nathan's AirPods", transport: "bluetooth") == "AirPods")
precondition(HeadphoneRoute.kind(name: "AIRPODS Pro", transport: "bluetooth le") == "AirPods")
precondition(HeadphoneRoute.kind(name: "Renamed earbuds", transport: "bluetooth") == "bluetooth")
precondition(HeadphoneRoute.kind(name: "AirPods speaker", transport: "speaker") == nil)
precondition(HeadphoneRoute.kind(name: "Headphones", transport: "wired") == "wired")
precondition(HeadphoneRoute.volumePercent(0) == 0)
precondition(HeadphoneRoute.volumePercent(0.43) == 43)
precondition(HeadphoneRoute.volumePercent(1) == 100)
precondition(HeadphoneRoute.volumePercent(-0.1) == nil)
precondition(HeadphoneRoute.volumePercent(1.1) == nil)
precondition(HeadphoneRoute.volumePercent(.nan) == nil)
let inputs = [(id: "bose", name: "Bose"), (id: "hfp", name: "AirPods Pro")]
precondition(HeadphoneRoute.matchingInput(inputs, outputID: "a2dp", outputName: "airpods pro") == "hfp")
precondition(HeadphoneRoute.matchingInput(inputs, outputID: "hfp", outputName: "Renamed") == "hfp")
precondition(HeadphoneRoute.matchingInput(inputs, outputID: "other", outputName: "Other headset") == nil)
precondition(HeadphoneRoute.matchingInput([], outputID: "hfp", outputName: "AirPods Pro") == nil)
print("15 headphone route checks passed")
