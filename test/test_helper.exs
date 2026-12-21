# The :ds4 suite needs a running ds4-server and is excluded by default.
# PEA_DS4_BASE_URL selects a remote endpoint when needed:
#
#     mix test --include ds4
#
ExUnit.start(exclude: [:ds4])
