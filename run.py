"""Cross-platform loopback launcher. Import the app only after selecting a mode."""
import argparse
import os

import uvicorn


def main():
    parser = argparse.ArgumentParser(description="Run the local Wemo dashboard")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--control", action="store_true", help="Enable physical controls and routines")
    mode.add_argument("--setup", action="store_true", help="Enable experimental Wi-Fi setup")
    args = parser.parse_args()
    os.environ.pop("WEMO_HOST", None)
    os.environ["WEMO_SETUP"] = str(int(args.setup))
    os.environ["WEMO_ALLOW_WRITES"] = str(int(args.control))
    uvicorn.run("api:app", host="127.0.0.1", port=8000)


if __name__ == "__main__":
    main()
