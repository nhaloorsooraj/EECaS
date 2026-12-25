# Runs the groups of tests next to each other, each with its own window and its own user folder. Called by run_tests.bat.
param([string]$Godot, [string]$Log, [string]$Only)
$groups = @(
	'run ribbon board_tools footprints barcodes constraints own_rules dense_boards panels factory_files board_3d auto_place lasso_and_paper own_boards part_footprint',      # together: run makes parts with "led" in their name, and ribbon searches for one
	'tabs inspect sheets pcb track_router symbol_editor drawing_tools other_tools oscilloscope arduino_libraries strange_files logic_analyser wireless spice boards avr_boards chip_units ibis add_parts debugger probes recovery plugins preferences_and_help start_page',
	'programmed_parts simulated_parts part_library library_and_editor typing kicad_files kicad_boards whole_drawing'
)
if ($Only) { $groups = @($Only) }
$real = $env:APPDATA
$jobs = foreach ($i in 0..($groups.Count - 1)) {
	$folder = Join-Path $env:TEMP "gui_test_$i"
	New-Item -ItemType Directory -Force $folder | Out-Null
	$env:APPDATA = $folder
	$env:GUI_TEST_ONLY = $groups[$i]
	$out = Join-Path $folder 'out.txt'
	$run = Start-Process $Godot -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err" `
		-ArgumentList '--path . --position -3000,-3000 --resolution 1440x900 --script res://tests/gui_test.gd'
	$null = $run.Handle      # without it the exit code is lost
	@{ run = $run; out = $out; name = $groups[$i] }
}
$env:APPDATA = $real
$bad = 0
foreach ($job in $jobs) {
	$job.run.WaitForExit()
	Get-Content $job.out, "$($job.out).err" | Add-Content $Log
	if ($job.run.ExitCode -ne 0 -or -not (Select-String -Quiet '^ALL PASSED' $job.out) -or (Select-String -Quiet '^SCRIPT ERROR' $job.out, "$($job.out).err")) {
		$bad++
		Add-Content $Log "FAIL  group '$($job.name)' ended with $($job.run.ExitCode)"
	}
}
exit $bad
