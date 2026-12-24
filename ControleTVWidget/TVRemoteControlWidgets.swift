import WidgetKit
import SwiftUI
import AppIntents

@available(iOS 18.0, *)
struct TVPowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.alanicolas.controletv.control.power") {
            ControlWidgetButton(action: SendTVKeyIntent(key: .power)) {
                Label("Ligar/Desligar TV", systemImage: "power")
            }
        }
        .displayName("Ligar/Desligar TV")
        .description("Liga ou desliga sua TV ativa mesmo com o iPhone bloqueado.")
    }
}

@available(iOS 18.0, *)
struct TVPlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.alanicolas.controletv.control.playpause") {
            ControlWidgetButton(action: SendTVKeyIntent(key: .playPause)) {
                Label("Play/Pause TV", systemImage: "playpause.fill")
            }
        }
        .displayName("Play/Pause TV")
        .description("Reproduz ou pausa o conteúdo na sua TV.")
    }
}

@available(iOS 18.0, *)
struct TVMuteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.alanicolas.controletv.control.mute") {
            ControlWidgetButton(action: SendTVKeyIntent(key: .mute)) {
                Label("Mudo TV", systemImage: "speaker.slash.fill")
            }
        }
        .displayName("Mudo TV")
        .description("Silencia ou reativa o som da TV.")
    }
}

@available(iOS 18.0, *)
struct TVVolumeUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.alanicolas.controletv.control.volup") {
            ControlWidgetButton(action: SendTVKeyIntent(key: .volumeUp)) {
                Label("Volume + TV", systemImage: "speaker.plus.fill")
            }
        }
        .displayName("Volume + TV")
        .description("Aumenta o volume da TV.")
    }
}

@available(iOS 18.0, *)
struct TVVolumeDownControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.alanicolas.controletv.control.voldown") {
            ControlWidgetButton(action: SendTVKeyIntent(key: .volumeDown)) {
                Label("Volume − TV", systemImage: "speaker.minus.fill")
            }
        }
        .displayName("Volume − TV")
        .description("Diminui o volume da TV.")
    }
}
