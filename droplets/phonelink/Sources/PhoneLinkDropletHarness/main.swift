import DroppyKit
import DroppyKitHarness
import PhoneLinkDroplet

@main
struct PhoneLinkHarness: DropletHarnessApp {
    static func makeDroplet() -> any Droplet {
        PhoneLinkDroplet()
    }
}
