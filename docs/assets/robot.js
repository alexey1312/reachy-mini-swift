// The joystick of the first screen. It moves the robot as the app does: drag to look around, let go to recentre.
// Without this script the robot stands awake and still, and the controls stay hidden.
(() => {
  const robot = document.querySelector("#robot");
  const stage = robot.closest(".stage");
  const pad = stage.querySelector(".pad");
  const knob = stage.querySelector(".knob");
  const power = stage.querySelector(".power");
  const head = robot.querySelector(".head");
  const goggles = robot.querySelector(".goggles");
  const glints = robot.querySelector(".glints");
  const antennas = [...robot.querySelectorAll(".antenna")];
  const rods = [...robot.querySelectorAll(".rods path")].map(rod => ({
    rod, from: rod.dataset.from.split(" ").map(Number), to: rod.dataset.to.split(" ").map(Number),
  }));
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");

  // A spring for each axis. The antennas are loose, so they swing after the head stops.
  const axis = (value, stiffness, damping) => ({ value, speed: 0, target: value, stiffness, damping });
  const x = axis(0, 130, 19);
  const y = axis(0, 130, 19);
  const up = axis(1, 45, 10);
  const sway = axis(0, 190, 5);
  const axes = [x, y, up, sway];
  let awake = true;
  let frame = 0;
  let last = 0;

  function draw() {
    const sunk = 1 - up.value;
    const dx = x.value * 46;
    const dy = y.value * 30 + sunk * 235;
    const turn = x.value * 5 + sunk * 5;
    head.setAttribute("transform", `translate(${dx} ${dy}) rotate(${turn} 512 620)`);
    goggles.setAttribute("transform", `translate(${x.value * 44} ${y.value * 46 + sunk * 26})`);
    glints.setAttribute("transform", `translate(${x.value * -14} ${y.value * -12})`);
    glints.style.opacity = Math.max(0, Math.min(1, up.value));
    for (const antenna of antennas) {
      const side = Number(antenna.dataset.side);
      const root = side < 0 ? "311 431" : "672 384";
      antenna.setAttribute("transform", `rotate(${side * (sunk * 88 + y.value * -8) - sway.value} ${root})`);
    }
    const angle = turn * Math.PI / 180;
    for (const { rod, from, to } of rods) {
      const [rx, ry] = [to[0] - 512, to[1] - 620];
      const tx = 512 + rx * Math.cos(angle) - ry * Math.sin(angle) + dx;
      const ty = 620 + rx * Math.sin(angle) + ry * Math.cos(angle) + dy;
      rod.setAttribute("d", `M${from} L${tx} ${ty}`);
    }
  }

  function step(now) {
    const time = Math.min(.032, (now - last) / 1000);
    last = now;
    sway.target = Math.max(-26, Math.min(26, x.speed * 5));
    let busy = false;
    for (const a of axes) {
      // Two half steps keep the loose spring stable on a slow display.
      for (let half = 0; half < 2; half++) {
        a.speed += ((a.target - a.value) * a.stiffness - a.speed * a.damping) * time / 2;
        a.value += a.speed * time / 2;
      }
      if (Math.abs(a.target - a.value) > .002 || Math.abs(a.speed) > .01) busy = true;
    }
    draw();
    frame = busy ? requestAnimationFrame(step) : 0;
  }

  function move() {
    if (reduced.matches) {
      for (const a of axes) [a.value, a.speed] = [a.target, 0];
      sway.value = 0;
      draw();
    } else if (!frame) {
      last = performance.now();
      frame = requestAnimationFrame(step);
    }
  }

  function look(px, py) {
    const length = Math.max(1, Math.hypot(px, py));
    [px, py] = [px / length, py / length];
    knob.style.transform = `translate(${px * 100}%, ${py * 100}%)`;
    if (!awake) return;
    [x.target, y.target] = [px, py];
    move();
  }

  function setAwake(value) {
    awake = value;
    up.target = value ? 1 : 0;
    [x.target, y.target] = [0, 0];
    power.textContent = value ? "Go to sleep" : "Wake up";
    pad.classList.toggle("off", !value);
    move();
  }

  function follow(event) {
    const box = pad.getBoundingClientRect();
    look((event.clientX - box.left - box.width / 2) / (box.width * .32),
      (event.clientY - box.top - box.height / 2) / (box.height * .32));
  }

  pad.addEventListener("pointerdown", event => {
    if (!awake) setAwake(true);
    pad.setPointerCapture(event.pointerId);
    pad.classList.add("held");
    follow(event);
  });
  pad.addEventListener("pointermove", event => pad.hasPointerCapture(event.pointerId) && follow(event));
  pad.addEventListener("lostpointercapture", () => {
    pad.classList.remove("held");
    look(0, 0);
  });

  const keys = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
  const held = new Set();
  const lookByKeys = () => {
    const sum = [...held].reduce(([a, b], key) => [a + keys[key][0], b + keys[key][1]], [0, 0]);
    look(...sum);
  };
  pad.addEventListener("keydown", event => {
    if (!keys[event.key]) return;
    event.preventDefault();
    if (!awake) setAwake(true);
    held.add(event.key);
    lookByKeys();
  });
  pad.addEventListener("keyup", event => held.delete(event.key) && lookByKeys());
  pad.addEventListener("blur", () => {
    held.clear();
    look(0, 0);
  });

  power.addEventListener("click", () => setAwake(!awake));
  stage.classList.add("live");

  // The page opens as a session does: the robot wakes up one time.
  if (!reduced.matches && !location.hash && !document.hidden) {
    [up.value, up.target] = [0, 0];
    setTimeout(() => setAwake(true), 450);
  }
  draw();
})();
