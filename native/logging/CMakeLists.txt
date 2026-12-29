# Shared spdlog setup for Vitro.exe.

add_library(jinc_logging STATIC log_setup.cpp)
target_compile_options(jinc_logging PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:/W4;/WX;/permissive-;/utf-8;/DUNICODE;/D_UNICODE>")
target_include_directories(jinc_logging PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(jinc_logging PUBLIC spdlog::spdlog)
if(VITRO_DEVELOPMENT)
    target_compile_definitions(jinc_logging PRIVATE VITRO_DEVELOPMENT)
endif()
