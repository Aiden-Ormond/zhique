cmake_minimum_required(VERSION 3.14)
project(zhique LANGUAGES CXX)

set(BINARY_NAME "智阅")
set(APPLICATION_ID "com.zhique.grader")

cmake_policy(SET CMP0063 NEW)

set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Flutter 生成的 windows/flutter 目录（由 flutter pub get / flutter build windows 生成）
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/flutter" flutter)
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/runner" runner)

set_target_properties(zhique_runner PROPERTIES
  OUTPUT_NAME "智阅"
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/runner/${CMAKE_BUILD_TYPE}"
)

install(TARGETS zhique_runner RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}")
install(DIRECTORY "${CMAKE_BINARY_DIR}/runner/${CMAKE_BUILD_TYPE}/data/" DESTINATION "${CMAKE_INSTALL_PREFIX}/data")
