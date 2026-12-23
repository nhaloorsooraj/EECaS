# Runs test.txt through the router: it must push track 5 aside and give it its length.
execute_process(COMMAND ${EXE} INPUT_FILE ${CMAKE_CURRENT_LIST_DIR}/test.txt OUTPUT_VARIABLE OUT RESULT_VARIABLE FAILED)
if (FAILED OR NOT OUT MATCHES "done 1;gone 5;" OR NOT OUT MATCHES "length [0-9.]+ tuned" OR OUT MATCHES "fail")
    message(FATAL_ERROR "${FAILED}\n${OUT}")
endif()
