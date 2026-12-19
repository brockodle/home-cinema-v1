/* global cast, castReceiverFramework */

(function () {
  const script = document.createElement("script");
  script.src =
    "https://www.gstatic.com/cast/sdk/libs/caf_receiver/v3/cast_receiver_framework.js";
  script.onload = () => {
    const core = document.createElement("script");
    core.src = "receiver-caf.js";
    document.body.appendChild(core);
  };
  document.head.appendChild(script);
})();
