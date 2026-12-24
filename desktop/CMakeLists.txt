cmake_minimum_required(VERSION 3.21)
project(book-corpus-desktop VERSION 0.2.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2 DBus Svg WebEngineQuick Test)
find_package(PkgConfig REQUIRED)
pkg_check_modules(LIBSECRET IMPORTED_TARGET libsecret-1)

file(GLOB desktop_sources CONFIGURE_DEPENDS src/*.cpp src/*.h)
list(REMOVE_ITEM desktop_sources ${CMAKE_SOURCE_DIR}/src/main.cpp)

add_library(book_corpus_desktop_core STATIC ${desktop_sources})
target_include_directories(book_corpus_desktop_core PUBLIC src)
target_link_libraries(book_corpus_desktop_core PUBLIC
  Qt6::Core
  Qt6::Gui
  Qt6::Network
  Qt6::Qml
  Qt6::Quick
  Qt6::QuickControls2
  Qt6::DBus
  Qt6::Svg
  Qt6::WebEngineQuick
)
target_compile_definitions(book_corpus_desktop_core PUBLIC
  BC_APP_VERSION="${PROJECT_VERSION}"
)
if(LIBSECRET_FOUND)
  target_link_libraries(book_corpus_desktop_core PUBLIC PkgConfig::LIBSECRET)
  target_compile_definitions(book_corpus_desktop_core PUBLIC BC_HAVE_LIBSECRET=1)
endif()
target_compile_options(book_corpus_desktop_core PUBLIC -Wall -Wextra)

add_executable(book-corpus-desktop src/main.cpp src/resources.qrc)
target_link_libraries(book-corpus-desktop PRIVATE book_corpus_desktop_core)

enable_testing()
add_executable(book_corpus_desktop_tests tests/desktop_tests.cpp src/resources.qrc)
target_link_libraries(book_corpus_desktop_tests PRIVATE book_corpus_desktop_core Qt6::Test)
add_test(NAME book_corpus_desktop_tests COMMAND book_corpus_desktop_tests)
set_tests_properties(book_corpus_desktop_tests PROPERTIES
  ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_FORCE_STDERR_LOGGING=1"
)

include(GNUInstallDirs)
install(TARGETS book-corpus-desktop RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES share/book-corpus.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES share/book-corpus.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
install(FILES ../LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/book-corpus-desktop)
