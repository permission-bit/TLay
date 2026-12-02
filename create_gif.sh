ffmpeg -i flappy.mov -c:v libx264 -c:a aac flappy.mp4
ffmpeg -i demo_klein.mp4 -vf "fps=12,scale=700:-1" -loop 0 demo.gif