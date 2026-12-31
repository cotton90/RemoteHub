RemoteHub

A macOS app that controls my home Windows PC and NAS from one small window. It works from home or away over Tailscale.

There is also an Android version: RemoteHubAndroid.

Why I made it

My PC sleeps when I'm not using it. I wanted to wake it, connect to it, and shut it down again from my Mac without opening several different tools.

Features
Power: wake the PC with Wake-on-LAN, then sleep, restart, or shut it down over SSH. The app waits and confirms the PC really went up or down.
Scheduled sleep: set a timer that runs on the PC, so it still works if the Mac is closed.
Remote desktop: connect with one click and turn off the PC's own monitors while connected.
Live status: connection, CPU, memory, lock screen, and display state.
NAS: see if it is on, and wake it through the home router.
Connection check: tests each step (Tailscale, remote desktop port, SSH, login) and shows where it fails.
How it works
The app connects to the PC over SSH and runs the PowerShell scripts in Resources/pc.
Wake-on-LAN doesn't travel over a VPN, so when I'm away the app asks the home router to send the wake signal on the local network.
The setup script turns off SSH password login and allows SSH and remote desktop only from Tailscale addresses.
Build

Needs macOS 14 or later and the Xcode command line tools.
