@echo off
rem Double-click to build and publish a new Smart Deadline update.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0publish-update.ps1"
