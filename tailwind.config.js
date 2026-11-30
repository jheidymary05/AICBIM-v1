/** @type {import('tailwindcss').Config} */
module.exports = {
  content: ["./apps/desktop/src/**/*.{html,ts}"],
  theme: {
    extend: {
      colors: {
        paper: "#F4F6F9",
        ink: "#141B26",
        line: "#E1E6ED",
        aicNavy: "#0B2A54",
        aicNavyDeep: "#071C3A",
        aicNavySoft: "#E9EEF5",
        aicTeal: "#1B9DA9",
        aicTealDeep: "#0F7480",
        aicTealSoft: "#E4F5F7",
        aicSilver: "#B8B7BD",
        aicBackground: "#F4F6F9"
      }
    }
  },
  plugins: []
}
