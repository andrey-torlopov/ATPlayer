import LibraryDomain
import PlaybackDomain
import SwiftUI
import UIKit

struct ATPlayerRootViewV0: View {
    @StateObject private var viewModel: ATPlayerViewModel
    @ObservedObject private var playbackService: AudioPlaybackState
    @StateObject private var presentation = PlayerPresentationState()
    @Environment(\.colorScheme) private var colorScheme

    init(viewModel: @autoclosure @escaping () -> ATPlayerViewModel) {
        let vm = viewModel()
        _viewModel = StateObject(wrappedValue: vm)
        _playbackService = ObservedObject(wrappedValue: vm.playbackState)
    }

    private var themeV0: AppThemeV0 {
        colorScheme == .dark ? AppThemeV0.dark : AppThemeV0.light
    }

    var body: some View {
        NavigationStack {
            RetroPlayerSurface(viewModel: viewModel, isVisible: !viewModel.showSettings && !viewModel.showImporter && !presentation.hasPresentation) {
            VStack(spacing: 10) {
                PlayerPanelViewV0(
                    viewModel: viewModel,
                    onSettings: { viewModel.showSettings = true }
                )

                NowPlayingVisualizerViewV0(
                    artworkData: viewModel.nowPlayingArtwork,
                    visualizerValues: playbackService.visualizer
                )

                PlaylistPanelViewV0(viewModel: viewModel)
                    .frame(maxHeight: .infinity)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(themeV0.background.ignoresSafeArea())
            }
            // Paint safe areas outside the nested snapshot host too.
            .background(themeV0.background.ignoresSafeArea())
            .navigationDestination(isPresented: $viewModel.showSettings) {
                SettingsViewV0(viewModel: viewModel)
                    .environment(\.themeV0, themeV0)
            }
        }
        .environment(\.themeV0, themeV0)
        .environment(\.playerPresentationActivity) { owner, isPresented in
            presentation.setPresented(isPresented, for: owner)
        }
        .fileImporter(
            isPresented: $viewModel.showImporter,
            allowedContentTypes: viewModel.supportedTypes,
            allowsMultipleSelection: true,
            onCompletion: viewModel.importFiles
        )
        .onAppear {
            viewModel.reloadSections()
        }
    }
}
