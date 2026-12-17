add_library(sdr_engine STATIC engine.cpp engine.hpp audio_buffer.cpp audio_buffer.hpp audio_trace.hpp
  recording_channel.cpp recording_channel.hpp
  recording_session.cpp recording_session.hpp recording_worker.cpp recording_worker.hpp)
target_link_libraries(sdr_engine PUBLIC sdr_core Qt6::Core)
if(WIN32)
    target_link_libraries(sdr_engine PRIVATE avrt)
endif()

add_library(sdr_controller STATIC controller.cpp controller.hpp appearance_files.cpp frequency_files.cpp activity_files.cpp archive_files.cpp iq_files.cpp audio_output.cpp audio_output.hpp
  receiver_status.cpp receiver_status.hpp)
target_link_libraries(sdr_controller PUBLIC sdr_engine Qt6::Gui Qt6::Multimedia)

qt_add_executable(sdr_app main.cpp spectrum_item.cpp spectrum_item.hpp window_chrome.cpp window_chrome.hpp)
set_target_properties(sdr_app PROPERTIES WIN32_EXECUTABLE TRUE)
if(WIN32)
  enable_language(RC)
  configure_file(app.rc.in "${CMAKE_CURRENT_BINARY_DIR}/sdr_app.rc" @ONLY)
  set_source_files_properties("${CMAKE_CURRENT_BINARY_DIR}/sdr_app.rc" PROPERTIES
    OBJECT_DEPENDS "${PROJECT_SOURCE_DIR}/assets/icon/sdrnext.ico")
  target_sources(sdr_app PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/sdr_app.rc")
endif()

function(sdr_add_icons target)
  set(sdr_icon_files)
  foreach(size IN ITEMS 16 20 24 32 40 48 64 96 128 256 512)
    list(APPEND sdr_icon_files "${PROJECT_SOURCE_DIR}/assets/icon/png/sdrnext-${size}.png")
  endforeach()
  qt_add_resources(${target} application_icons
    PREFIX "/icons"
    BASE "${PROJECT_SOURCE_DIR}/assets/icon/png"
    FILES ${sdr_icon_files})
endfunction()
sdr_add_icons(sdr_app)
target_link_libraries(sdr_app PRIVATE sdr_controller Qt6::Qml Qt6::Quick Qt6::QuickControls2)
qt_add_qml_module(sdr_app URI SDR VERSION 1.0 QML_FILES Main.qml DecoderPanel.qml RadioDecode.js SatellitePanel.qml Orbit.js SatelliteLib.js SpotMap.js Land.js Antennas.js MapAntennaPanel.qml SpotView.qml AntennaChart.qml DspChains.js SwlLog.js DspSwlPanel.qml DspPane.qml SwlPane.qml IqMath.js IqFormat.js IqPanel.qml IqGraph.qml Replay.js SpectrumLab.js ReplayPanel.qml ReplayGraph.qml ObservationStats.js Archive.js CollectionStore.qml CollectionPanel.qml StatisticsPane.qml ArchivePane.qml Activity.js Rules.js ActivityStore.qml ActivityPanel.qml RuleEditor.qml ChannelBank.js ScanLogic.js ChannelMonitor.qml ChannelPanel.qml TuningPanel.qml FilterPreview.qml TuningSession.qml Tuning.js Personalization.js PreferenceStore.qml FrequencyPane.qml FrequencyStore.qml FrequencyLibrary.js SpectrumAnalysis.qml SpectrumMath.js Appearance.qml GradientEditor.qml Appearance.js SpectrumControls.qml ChannelMarker.qml BrandTheme.qml BrandTokens.js WindowTitleBar.qml WindowResizeHandles.qml)
if(MSVC)
  foreach(target IN ITEMS sdr_app sdr_engine sdr_controller)
    target_compile_options(${target} PRIVATE /utf-8 /W4)
  endforeach()
endif()
install(TARGETS sdr_app RUNTIME DESTINATION bin)
if(SDR_INSTALL_LINUX_PORTABLE)
  if(NOT TARGET Qt6::QXcbIntegrationPlugin OR NOT TARGET Qt6::QWaylandIntegrationPlugin)
    message(FATAL_ERROR "The portable Linux package requires Qt XCB and Wayland platform plugins")
  endif()
  # Qt's default deployment can omit Wayland even when it is installed in the SDK.
  qt6_generate_deploy_script(
    TARGET sdr_app
    OUTPUT_SCRIPT sdr_deploy_script
    CONTENT [[
qt_deploy_qml_imports(TARGET sdr_app PLUGINS_FOUND qml_plugins)
qt_deploy_runtime_dependencies(
  EXECUTABLE "$<TARGET_FILE:sdr_app>"
  ADDITIONAL_MODULES ${qml_plugins}
  INCLUDE_PLUGINS qxcb qwayland
  GENERATE_QT_CONF
  NO_TRANSLATIONS)
]])
  install(SCRIPT "${sdr_deploy_script}")
  find_program(SDR_DPKG_QUERY dpkg-query REQUIRED)
  find_program(SDR_PATCHELF patchelf REQUIRED)
  configure_file("${PROJECT_SOURCE_DIR}/cmake/InstallLinuxPortableRuntime.cmake.in"
    "${CMAKE_CURRENT_BINARY_DIR}/InstallLinuxPortableRuntime.cmake" @ONLY)
  install(SCRIPT "${CMAKE_CURRENT_BINARY_DIR}/InstallLinuxPortableRuntime.cmake")
  file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/portable.txt" "")
  install(FILES "${CMAKE_CURRENT_BINARY_DIR}/portable.txt" DESTINATION bin)
  install(FILES
    "${PROJECT_SOURCE_DIR}/LICENSE"
    "${PROJECT_SOURCE_DIR}/THIRD_PARTY_NOTICES.md"
    "${PROJECT_SOURCE_DIR}/docs/USER_GUIDE.md"
    DESTINATION .)
  install(DIRECTORY "${PROJECT_SOURCE_DIR}/third_party/licenses/" DESTINATION licenses/upstream)
  install(DIRECTORY "${PROJECT_SOURCE_DIR}/third_party/linux-qt/" DESTINATION licenses/linux-qt)
  install(DIRECTORY "${QT6_INSTALL_PREFIX}/sbom/" DESTINATION licenses/qt-sbom OPTIONAL
    FILES_MATCHING PATTERN "*.spdx" PATTERN "*.spdx.json")
endif()

# Shared by the receiver and its QML integration tests; fonts travel with the executable.
function(sdr_add_brand_fonts target)
  qt_add_resources(${target} brand_fonts
    PREFIX "/fonts"
    BASE "${PROJECT_SOURCE_DIR}/assets/fonts"
    FILES
      "${PROJECT_SOURCE_DIR}/assets/fonts/IBMPlexSans-Regular.ttf"
      "${PROJECT_SOURCE_DIR}/assets/fonts/IBMPlexSans-Medium.ttf"
      "${PROJECT_SOURCE_DIR}/assets/fonts/IBMPlexSans-SemiBold.ttf"
      "${PROJECT_SOURCE_DIR}/assets/fonts/IBMPlexMono-Regular.ttf"
      "${PROJECT_SOURCE_DIR}/assets/fonts/IBMPlexMono-Medium.ttf")
endfunction()
sdr_add_brand_fonts(sdr_app)
install(FILES "${PROJECT_SOURCE_DIR}/assets/fonts/OFL.txt"
  DESTINATION licenses/IBM-Plex)
