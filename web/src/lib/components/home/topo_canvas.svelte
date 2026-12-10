<script lang="ts">
    import { theme } from "#lib/stores/theme_store.ts";
    import { onMount } from "svelte";

    interface Props {
        // "dark" pins white contours for bands that stay dark in both themes.
        tone?: "auto" | "dark";
    }

    let { tone = "auto" }: Props = $props();

    // Contour-field constants shared with the docs hero canvas
    // (docs/src/pages/index.astro) and the app's TopographyBackground.
    const LEVELS = 24;
    const NOISE_SCALE = 0.0028;
    const AMPLITUDE = 0.095;
    const STEP_PX = 4;
    const FRAME_MS = 33;

    let canvas: HTMLCanvasElement;

    function hash(ix: number, iy: number): number {
        const n = Math.sin(ix * 127.1 + iy * 311.7) * 43758.5453;
        return n - Math.floor(n);
    }

    function smoothstep(x: number): number {
        return x * x * (3 - 2 * x);
    }

    function valueNoise(x: number, y: number): number {
        const xi = Math.floor(x),
            yi = Math.floor(y);
        const u = smoothstep(x - xi),
            v = smoothstep(y - yi);
        const a = hash(xi, yi),
            b = hash(xi + 1, yi);
        const c = hash(xi, yi + 1),
            d = hash(xi + 1, yi + 1);
        return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
    }

    function fbm(x: number, y: number): number {
        const v =
            valueNoise(x, y) * 0.5 +
            valueNoise(x * 2.1 + 1.7, y * 2.1 + 9.2) * 0.25 +
            valueNoise(x * 4.3 + 4.3, y * 4.3 + 2.8) * 0.125;
        return (v / 0.875) * 2 - 1;
    }

    onMount(() => {
        const ctx = canvas.getContext("2d");
        if (!ctx) return;

        const reducedMotion = window.matchMedia(
            "(prefers-reduced-motion: reduce)",
        ).matches;

        let w = 0,
            h = 0;
        let t = 2.4;
        let mouseX = 0.5,
            targetMouseX = 0.5;
        let rafId: number | null = null;
        let lastFrame = 0;
        let visible = true;

        function drawFrame(): void {
            if (!w || !h || !ctx) return;
            const dark = tone === "dark" || $theme === "dark";
            const rgb = dark ? "255,255,255" : "0,0,0";

            ctx.clearRect(0, 0, w, h);
            mouseX += (targetMouseX - mouseX) * 0.08;

            const steps = Math.max(2, Math.ceil(w / STEP_PX));
            for (let i = 0; i < LEVELS; i++) {
                const progress = i / (LEVELS - 1);
                const baseY = h * (0.05 + 0.92 * progress);
                const parallax =
                    (mouseX - 0.5) * w * 0.03 * (0.2 + progress * 0.8);
                // Dark strokes on a light field need more weight to read; on
                // dark, the upper lines get a floor so the headline zone
                // still carries the terrain.
                const opacity = dark
                    ? 0.034 + progress * 0.066
                    : (0.018 + progress * 0.062) * 1.6;

                ctx.beginPath();
                ctx.strokeStyle = `rgba(${rgb},${opacity.toFixed(3)})`;
                ctx.lineWidth = 0.3 + progress * 0.8;
                for (let j = 0; j <= steps; j++) {
                    const x = (j / steps) * w;
                    const nx = (x + parallax) * NOISE_SCALE + t * 0.07;
                    const ny = baseY * NOISE_SCALE * 0.55 + i * 0.18;
                    const y = baseY + fbm(nx, ny) * h * AMPLITUDE;
                    j === 0 ? ctx.moveTo(x, y) : ctx.lineTo(x, y);
                }
                ctx.stroke();
            }
        }

        function tick(now: number): void {
            rafId = requestAnimationFrame(tick);
            if (now - lastFrame < FRAME_MS) return;
            // Advance at the docs canvas' rate of 0.003 per 60 Hz frame,
            // clamped so a long stall does not jump the field.
            t += (0.003 * Math.min(now - lastFrame, 100)) / 16.7;
            lastFrame = now;
            drawFrame();
        }

        function resume(): void {
            if (reducedMotion || rafId !== null || !visible || document.hidden)
                return;
            lastFrame = performance.now();
            rafId = requestAnimationFrame(tick);
        }

        function pause(): void {
            if (rafId !== null) {
                cancelAnimationFrame(rafId);
                rafId = null;
            }
        }

        function resize(): void {
            const parent = canvas.parentElement;
            if (!parent || !ctx) return;
            const dpr = Math.min(window.devicePixelRatio || 1, 2);
            w = parent.offsetWidth;
            h = parent.offsetHeight;
            canvas.width = Math.round(w * dpr);
            canvas.height = Math.round(h * dpr);
            ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
            drawFrame();
        }

        const ro = new ResizeObserver(resize);
        ro.observe(canvas.parentElement!);

        const io = new IntersectionObserver((entries) => {
            visible = entries.some((e) => e.isIntersecting);
            visible ? resume() : pause();
        });
        io.observe(canvas);

        function onVisibility() {
            document.hidden ? pause() : resume();
        }
        function onMouseMove(e: MouseEvent) {
            targetMouseX = e.clientX / window.innerWidth;
        }

        document.addEventListener("visibilitychange", onVisibility);
        document.addEventListener("mousemove", onMouseMove, { passive: true });

        const unsubscribeTheme = theme.subscribe(() => drawFrame());

        resize();
        resume();

        return () => {
            pause();
            ro.disconnect();
            io.disconnect();
            unsubscribeTheme();
            document.removeEventListener("visibilitychange", onVisibility);
            document.removeEventListener("mousemove", onMouseMove);
        };
    });
</script>

<canvas bind:this={canvas} aria-hidden="true"></canvas>

<style>
    canvas {
        position: absolute;
        inset: 0;
        width: 100%;
        height: 100%;
        display: block;
        pointer-events: none;
    }
</style>
