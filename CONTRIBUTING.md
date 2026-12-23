# Help with EECaS

## Report a bug

Choose **Help > Feedback** in the program, or open an [issue](https://github.com/nhaloorsooraj/EECaS/issues/new/choose). A good report has:

1. The version, from **Help > About EECaS**.
2. The steps that lead to the error, starting with an empty project or an example.
3. What you expected, and what happened.
4. The project file, if it is not secret. Issues are public.

## Change the program

1. Read [docs/README.md](docs/README.md): how the source is arranged, how to build and test.
2. Open an issue first if the change is large.
3. Keep to the style of the files around: short functions, and comments that say why.
4. C code has to compile with GCC on Windows and Linux.
5. Run the tests: `app\tests\run_tests.bat` has to end with `ALL PASSED`.
6. Update the manual in `app/help/guide` when something works differently, and add a line to [CHANGELOG.md](CHANGELOG.md).

What you send is under the GPL 3, like the rest. Name the source and the licence of code or parts that others wrote.
