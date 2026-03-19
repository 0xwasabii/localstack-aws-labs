exports.handler = async (event) => {
  const mode = process.env.TRANSFORM_MODE || "default";
  return {
    statusCode: 200,
    body: JSON.stringify({
      message: "Data transformed",
      mode: mode,
      input: event,
    }),
  };
};
